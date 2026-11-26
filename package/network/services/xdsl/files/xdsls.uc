#!/usr/bin/env ucode

'use strict';

import { access, open, popen } from 'fs';
import * as io from 'io';
import * as socket from 'socket';
import { pack, unpack}  from 'struct';
import * as uloop from 'uloop';
import { app, instance } from './xdsl.uc';

/* strace -f -s99999 -e trace=open,write,close,execve /userfs/bin/remote_board
 *
 * startup
 *   brctl delif br0 eth0.1
 *   ifconfig br0 0.0.0.0
 *   ifconfig br0 down
 *   ifconfig eth0.1 hw ether 00:aa:bb:01:23:48
 *   /userfs/bin/vconfig add eth0.1 500
 *   ifconfig eth0.1.500 up
 *
 *   dsl_config_up()
 *
 *   echo 1 > /proc/tc3162/vlan_tag_sw		ENOENT!
 *   /userfs/bin/fe add eth 88b5
 *
 * trained -> up
 *   /proc/tc3162/vdsl_interface_config
 *   ptm: rmmod mt7510sar.ko
 *        sys memwl bfb00070 2
 *        insmod /lib/modules/mt7510ptm.ko
 *        echo 1 > /proc/tc3162/ptm_swReset
 */

const DATA_VID = 2000;
const MODULATION = [
	[ "t1.413", false ],
	[ "gdmt", false ],
	[ "glite", false ],
	[ "adsl2", false ],
	[ "adsl2plus", false ],
	[ "adsl2plus_multi", false ],
	[ "vdsl2", true ],
	[ "multimode", true ],
];
const MODULATION_AUTO = length(MODULATION) - 1;
const ANNEX = [
	"a",
	"b",
	"i",
	"m",
	"al",
	"aijlm",
	"j",
	"bj",
	"auto",
];
const ANNEX_AUTO = length(ANNEX) - 1;
const PROFILES_COUNT = 9;
const PROFILES_MASK = (1 << 9) - 1;

let server = {
	config: {
		modulation: MODULATION_AUTO,
		annex: ANNEX_AUTO,
		bitswap: true,
		sra: false,
		profiles: PROFILES_MASK,
	},
	metrics: {},

	read_map: function(filename) {
		let map = {};
		let fp = open(filename, 'r');
		if (!fp)
			return map;
		for (let line = fp.read("line"); length(line); line = fp.read("line")) {
			let kv = split(line, ":");
			if (length(kv) == 2)
				map[kv[0]] = trim(kv[1]);
		}
		return map;
	},
	tcci_cmd: function(cmd) {
		printf("executing tcci command: %s\n", cmd);
		return instance.write_oneline("/proc/tc3162/tcci_cmd", cmd);
	},
	exec: function(cmd) {
		let ret = popen(cmd).close();
		if (ret != 0)
			instance.error = `exec \"${cmd}\": ${ret}"`;
		return ret == 0;
	},

	switch_modulation: function(atm, ptm) {
		if (!atm && access('/sys/module/mt7510sar', 'x'))
			if (!instance.exec("rmmod mt7510sar"))
				return false;
		if (!ptm && access('/sys/module/mt7510ptm', 'x'))
			if (!instance.exec("rmmod mt7510ptm"))
				return false;

		if (ptm && !access('/sys/module/mt7510ptm', 'x')) {
			instance.tcci_cmd("sys memwl bfb00070 2"); // qdma_wan chipcfg=PTM
			return instance.exec("insmod /lib/modules/mt7510ptm.ko");
		} else if (atm && !access('/sys/module/mt7510sar', 'x')) {
			instance.tcci_cmd("sys memwl bfb00070 3"); // qdma_wan chipcfg=ATM
			return instance.exec("insmod /lib/modules/mt7510sar.ko");
		}

		return true;
	},

	smux_ioctl: function(cmd, type, link, dev, mode, vid) {
		let sock = socket.create(socket.AF_INET, 2, 0);
		if (!sock)
			return -1;
		let buf = pack(">II16s16sBH21s", cmd, type, link, dev, mode, vid, "");
		return io.from(sock).ioctl(io.IOC_DIR_WRITE, 0x89c0, null, buf);
	},
	smux_add: function(link, dev, mode, vid) {
		printf("creating smux %s for vid %u\n", dev, vid);
		return instance.smux_ioctl(0 /*add*/, 4 /*bridge*/, link, dev, mode, vid) == 0;
	},
	smux_del: function(dev) {
		printf("deleting smux %s\n", dev);
		return instance.smux_ioctl(1 /*rem*/, 0, "", dev, 0, 0) == 0;
	},

	set_config: function() {
		instance.tcci_cmd("wan adsl opencmd " + MODULATION[this.config.modulation][0]);
		if (MODULATION[this.config.modulation][1]) {
			let profile = "";
			for (let i = 0; i < PROFILES_COUNT; i++)
				profile += (instance.config.profiles & (1 << i)) ? " 1" : " 0";
			instance.tcci_cmd("wan ghs set profile manual" + profile);
		}
		// [a|b|i|j|al][m][bj][aijlm][auto][auto_j][auto_m][auto_jm]
		instance.tcci_cmd("wan ghs set annex " + ANNEX[instance.config.annex]);
		instance.tcci_cmd("wan adsl reset");
		instance.tcci_cmd("wan dmt aoc bitswap " + (instance.config.bitswap ? "on on" : "off off"));
		// [0/1/2/3]: OlrOff/OlrOn/SRAOFF/SRAON
		instance.tcci_cmd("wan dmt2 set olr " + (instance.config.sra ? "3" : "2")); //TODO is that a valid cmd?
		instance.tcci_cmd("wan adsl open");
	},

	startup: function() {
		// remove the local vlan
		instance.netif_vlan_delete(instance.interface_link, DATA_VID);

		let map = {};
		let line = instance.read_oneline("/proc/tc3162/adsl_fwver");
		for (let pair in split(line, " ")) {
			let kv = split(pair, ":");
			if (length(kv) == 2)
				map[kv[0]] = kv[1];
		}

		if ("HwVer" in map)
			instance.metrics["hardware_version"] = map["HwVer"];
		if ("FwVer" in map)
			instance.metrics["firmware_version"] = map["FwVer"];

		uloop.interval(2000, () => instance.poll());

		printf("xdsl server started on interface %s\n", instance.interface);
		printf("server metrics = %.J\n", instance.metrics);

		if (!instance.switch_modulation(false, false))
			return false;

		instance.set_config();
	},

	shutdown: function() {
		// remove the local vlan
		instance.netif_vlan_delete(instance.interface_link, DATA_VID);

		instance.switch_modulation(false, false);
	},

	poll: function() {
		// TODO
	},

	// vendor opcodes
	// https://github.com/hitech95/openwrt_tplink_vx830v_rbctrl-dsl/blob/master/docs/xdsl/responses.md
	command_1: function(payload) { // dsl_config_up
		if (length(payload) != 12)
			return false;
		let v = unpack(">BBBBII", payload);

		let change = false;
		let load = function(key, value) {
			if (instance.config[key] != value) {
				printf("config changed: %s: %s -> %s\n", key, instance.config[key], value);
				instance.config[key] = value;
				change = true;
			}
		};

		load("modulation", v[0]);
		load("annex", v[1]);
		load("bitswap", v[2] != 0);
		load("sra", v[3] != 0);
		load("profiles", v[4]);

		if (change)
			instance.set_config();

		return 0;
	},
	command_2: function(payload) { // dsl_get_line_obj
		if (payload)
			return false;
		//printf("dsl_get_line_obj\n");

		/* /proc/tc3162/xdsl_stats
			status:linktype
			offline: "0:3"
			online: "1:2"
		*/

		// TODO really? reconstruct values based on that mess?
		let map = instance.read_map("/proc/tc3162/adsl_stats");
		let link = {
			"down": 2,
			"wait for init": 4,
			"initializing": 3,
			"up": 1,
		}[map["ADSL link status"]];

		if (link != 1)
			return pack(">IB58s", 0, link, "");

		let modulation = {
			"ANSI T1.413": 0,
			"G.DMT": 1,
			"G.LITE": 2,
			"ADSL2": 3,
			"ADSL2 PLUS": 4,
			"VDSL2": 6,
		}[map["Adsl Standard"]];
		let vdsl = map["Adsl Standard"] == "VDSL2";

		// TODO
		return pack(">IBBBBIIIIIIIIIIIIBHI", 0, link, modulation, modulation == 6 ? 1 : 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
	},
	command_3: function(payload) { // dsl_config_down
		if (payload)
			return false;
		//printf("dsl_config_down\n");
		instance.tcci_cmd("wan adsl close");
		return 0;
	},
	command_4: function(payload) { // dsl_get_channel_stats
		if (payload)
			return false;
		//printf("dsl_get_channel_stats\n");
		return pack(">IIIIIII", 0, 0, 0, 0, 0, 0, 0); // TODO
	},
	command_5: function(payload) { // atm_link_add
		if (length(payload) != 18)
			return false;
		let v = unpack(">BBHIIIBBHBHB", payload);
		printf("TODO atm_link_add: qos=%u vpi=%u vci=%u pcr=%u scr=%u mbs=%u encap=%u type=%u vlan=%u tag=%s vid=%u prio=%u\n",
			v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9] != 0, v[10], v[11]);

		if (!instance.switch_modulation(true, false))
			return 1;

		return 255;
	},
	command_6: function(payload) { // atm_link_del
		if (length(payload) != 3)
			return false;
		let v = unpack(">HB", payload);
		printf("TODO atm_link_del: vlan=%u delete=%s\n", v[0], v[1] == 3);
		return 255;
	},
	command_15: function(payload) { // ptm_link_add
		if (length(payload) != 8)
			return false;
		let v = unpack(">BHHBH", payload);
		printf("adding ptm link: enable=%s vid=%u priority=%u vlan=%u\n", v[0] != 0, v[1], v[2], v[4]);

		if (!instance.switch_modulation(false, true))
			return 1;
		if (!instance.netif_updown("nas8", true))
			return 2;
		if (!instance.smux_add("nas8", "nas8_0", 3 /*vlan_mode=tag*/, v[1]))
			return 3;
		if (!instance.netif_updown("nas8_0", false))
			return 4;
		if (!instance.netif_set_mac("nas8_0", "fe:ff:ff:ff:ff:01"))
			return 5;
		let vlan = instance.netif_vlan_create(instance.interface_link, v[4], null, false);
		if (!vlan)
			return 6;
		if (!instance.netif_set_mac(vlan, "00:aa:bb:00:00:00"))
			return 7;
		if (!instance.netif_bridge_create_and_add("br2", [ vlan, "nas8_0" ]))
			return 8;
		if (!instance.netif_updown("nas8_0", true))
			return 9;
		if (!instance.netif_updown(vlan, true))
			return 10;
		if (!instance.netif_updown("br2", true))
			return 11;
		if (!instance.write_oneline("/proc/tc3162/ptm_swReset", "1"))
			return 12;

		print("ptm link added\n");
		return 0;
	},
	command_16: function(payload) { // ptm_link_del
		if (length(payload) != 3)
			return false;
		let v = unpack(">HB", payload);

		if (v[0] != DATA_VID) {
			printf("refusing to delete ptm link with vlan %u\n", v[0]);
			return 1;
		}

		// TODO whats !=3 for?
		if (v[1] != 3) {
			printf("unsupported type %u on ptm link\n", v[1]);
			return 1;
		}

		instance.netif_bridge_delete("br2");
		instance.netif_vlan_delete(instance.interface_link, v[0]);
		if (instance.netif_exists("nas8_0")) {
			instance.netif_updown("nas8_0", false);
			instance.smux_del("nas8_0");
		}
		if (instance.netif_exists("nas8"))
			instance.netif_updown("nas8", false);
		return 0;
	},
	command_20: function(payload) { // the command *SETS* the eth0.1.500 mac
		if (length(payload) != 6)
			return false;
		let v = unpack(">6*", payload);
		printf("ignoring set_mac: mac=%s\n", hexenc(v[0]));
		return 1;
	},

	// custom opcodes
	command_32: function(payload) {
		if (payload)
			return false;
		print("sending server metrics\n");
		return sprintf("%J", instance.metrics);
	},
};
proto(server, app);

if (!server.run("eth0.1")) {
	if (instance.error)
		print(instance.error, "\n");
	return 1;
}

return 0;
