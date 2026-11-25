#!/usr/bin/env ucode

'use strict';

import { pack, unpack}  from 'struct';
import * as uci from 'uci';
import * as uloop from 'uloop';
import * as ubus from 'ubus';
import { app, instance } from 'xdsl';

const DATA_VID = 2000;
const DATA_IFNAME = "dsl0";

const CONFIG_ENCAP = {
	llc: 0,
	vcmux: 1,
};
const CONFIG_LINK = {
	eoa: 0,
	pppoa: 6,
	ipoa: 7,
};

// 0,2=NoSignal · 1=Up · 3=Init · 4=Establishing
const STATE = [
	[ 3, "Silent",                      "down" ],      // LSTATE_MAP_SILENT
	[ 7, "Showtime with TC-Layer sync", "up" ],        // LSTATE_MAP_SHOWTIME_TC_SYNC
	[ 3, "Silent",                      "down" ],      // LSTATE_MAP_SILENT
	[ 5, "Training",                    "training" ],  // LSTATE_MAP_FULL_INIT
	[ 4, "Handshake",                   "handshake" ], // LSTATE_MAP_HANDSHAKE
];
const MODULATION = [
	[ "T1.413",    "ADSL1" ],
	[ "G.992.1",   "ADSL G.dmt" ],
	[ "G.992.2",   "ADSL G.lite" ],
	[ "G.992.3/4", "ADSL2 G.dmt.bis" ],
	[ "G.992.5",   "ADSL2+" ],
	[ "G.992.x",   "ADSL auto-select" ], // config only
	[ "G.993.2",   "VDSL2" ],
	[ "G.99x",     "xDSL auto-select" ], // config only
];
const MODULATION_AUTO = length(MODULATION) - 1;
const ANNEX = [ "A", "B", "I", "M", "A/L", "A/L/M", "J", "B/J", "auto", ];
const ANNEX_AUTO = length(ANNEX) - 1; // config only
const PROFILES = [ "35b", "30a", "17b", "12b", "12a", "8d", "8c", "8b", "8a" ];
const PROFILES_TOP = (1 << (length(PROFILES) - 1));
const PROFILES_MASK = (1 << length(PROFILES)) - 1;

let client = {
	config: {
		vid: 0,
		// needed? modulation,
		// needed? annex,
		bitswap: true,
		sra: false,
		// needed? profile,
		vpi: 8,
		vci: 35,
		encap: 0,
		link: 0,
	},
	conn: null,
	line: [],
	line_time: 0,
	stats: [],
	metrics: {
		chipset: "EcoNet EN75xx",
	},

	startup: function() {
		// remove the local vlan
		instance.netif_vlan_delete(instance.interface_link, DATA_VID);

		instance.conn = ubus.connect();
		if (!instance.conn) {
			instance.error = "couldn't connect to ubus";
			return false;
		}

		if (!instance.conn.publish("dsl", {
			reload: {
				call: req => {
					let res = instance.reload() ? ubus.STATUS_OK : ubus.STATUS_INVALID_ARGUMENT;
					req.reply(null, res);
				},
			},
			resync: {
				call: req => {
					instance.resync();
					req.reply();
				},
			},
			metrics: {
				call: req => req.reply(instance.get_metrics()),
				args: { ubus_rpc_session: '' },
			},
			statistics: {
				call: req => req.reply(),
				args: { ubus_rpc_session: '' },
			},
			dump: {
				call: req => req.reply({
					config: instance.config,
					line: instance.line,
					stats: instance.stats,
				})
			},
		})) {
			instance.error = ubus.error();
			return false;
		}

		uloop.signal('SIGHUP', () => {
			print("received SIGHUP\n");
			instance.reload();
		});

		uloop.timer(1, () => {
			// remove any dangling remote vlan
			instance.send_link_del(true, DATA_VID);
			instance.send_link_del(false, DATA_VID);
		});

		uloop.interval(1000, () => instance.poll());

		printf("xdsl client started on interface %s\n", instance.interface);
		instance.reload(true);
	},

	shutdown: function() {
		// remove local and the remote vlans
		instance.netif_vlan_delete(instance.interface_link, DATA_VID);

		if (instance.sock) {
			instance.send_link_del(true, DATA_VID);
			instance.send_link_del(false, DATA_VID);
		}

		instance.conn?.disconnect();
	},

	is_up: function() {
		return instance.line[1] == 1;
	},

	poll: function() {
		if ((length(instance.line) > 0) && (clock(true)[0] - instance.line_time > 10)) {
			print("remote is not reachable anymore\n");
			instance.line = [];
		}

		if (instance.sock)
			instance.send_get_line_obj();

		if (instance.is_up())
			instance.send_send_get_channel_stats();
	},

	create_vlan: function(ptm) {
		printf("remote %s link established, creating local vlan\n", ptm ? "ptm" : "atm");
		if (!instance.netif_vlan_get_or_create(instance.interface_link, DATA_VID, DATA_IFNAME, true)) {
			instance.error = `error creating vlan: ${instance.error}`;
			uloop.end();
		}
	},

	get_remote_error: function(fn, payload) {
		if (length(payload) != 4)
			return null;
		let v = unpack(">I", payload);
		if (v[0] != 0)
			printf("%s: remote error: %s\n", fn, v[0]);
		return v[0];
	},
	check_remote_error: function(fn, payload) {
		let error = instance.get_remote_error(fn, payload);
		if (error == null)
			return false;
	},

	// vendor opcodes
	// https://github.com/hitech95/openwrt_tplink_vx830v_rbctrl-dsl/blob/master/docs/xdsl/payloads.md
	response_1: function(payload) { // dsl_config_up
		return instance.check_remote_error("dsl_config_up", payload);
	},
	response_2: function(payload) { // dsl_get_line_obj
		if (length(payload) != 63)
			return false;

		let v = unpack(">IBBBBIIIIIIIIIIIIBHI", payload);
		if (v[0] != 0) {
			printf("ignoring dsl_get_line_obj response: remote error %d\n", v[0]);
			return;
		}

		if (length(instance.line) < 1)
			uloop.timer(1, () => {
				print("remote is now reachable\n");
				instance.send_config_up(MODULATION_AUTO, ANNEX_AUTO,
					instance.config.bitswap, instance.config.sra, PROFILES_MASK);
				// our custom server opcode to get server side metrics
				instance.send_command(32);
			});

		instance.line_time = clock(true)[0];
		let old_state = instance.line[1];
		instance.line = v;

		if (old_state == v[1])
			return;

		printf("link state change: %s => %s\n", old_state ? STATE[old_state][2] : "?", STATE[v[1]][2]);
		instance.conn.call("service", "event", {
			type: "dsl.line." + STATE[v[1]][2],
			data: {},
		});

		// remove local vlan if line is not up
		if (!instance.is_up()) {
			instance.netif_vlan_delete(instance.interface_link, DATA_VID);
			return;
		}

		let modulation = MODULATION[instance.line[2]], ptm = instance.line[2] == 6;
		printf("modulation is %s (%s), creating remote %s link\n",
			modulation[0], modulation[1], ptm ? "ptm" : "atm");
		// remove the remote vlan first, then set up the new one
		if (ptm) {
			instance.send_link_del(true, DATA_VID);
			uloop.timer(50, () => instance.send_link_ptm_link_add(true, instance.config.vid, DATA_VID));
		} else {
			instance.send_link_del(false, DATA_VID);
			uloop.timer(50, () => instance.send_atm_link_add(true, instance.config.vpi, instance.config.vci,
				instance.config.encap, instance.config.link, instance.config.vid, DATA_VID));
		}
	},
	response_3: function(payload) { // dsl_config_down
		return instance.check_remote_error("dsl_config_down", payload);
	},
	response_4: function(payload) { // dsl_get_channel_stats
		if (length(payload) != 28)
			return false;

		let v = unpack(">IIIIIII", payload);
		if (v[0] != 0) {
			printf("ignoring dsl_get_channel_stats response: remote error %d\n", v[0]);
			return;
		}

		instance.stats = v;
	},
	response_5: function(payload) { // atm_link_add
		let ret = instance.get_remote_error("atm_link_add", payload);
		if (ret == null)
			return false;

		if (ret != 0) {
			printf("remote failed to setup atm link, retrying\n");
			instance.send_link_del(false, DATA_VID);
			instance.line = [];
			return;
		}

		uloop.timer(50, () => instance.create_vlan(false));
	},
	response_6: function(payload) { // atm_link_del
		return instance.check_remote_error("atm_link_del", payload);
	},
	response_15: function(payload) { // ptm_link_add
		let ret = instance.get_remote_error("ptm_link_add", payload);
		if (ret == null)
			return false;

		if (ret != 0) {
			printf("remote failed to setup ptm link, retrying\n");
			instance.send_link_del(true, DATA_VID);
			instance.line = [];
			return;
		}

		uloop.timer(50, () => instance.create_vlan(true));
	},
	response_16: function(payload) { // ptm_link_del
		return instance.check_remote_error("ptm_link_del", payload);
	},

	// custom opcodes
	response_32: function(payload) {
		if (!payload)
			return false;
		let metrics;
		try {
			metrics = json(payload);
		} catch (e) {
			return false;
		}
		printf("server metrics = %.J\n", metrics);
		instance.metrics = { ...instance.metrics, ...metrics, };
	},

	send_config_up: function(modulation, annex, bitswap, sra, profile) {
		let payload = pack(">BBBBII", modulation, annex, bitswap, sra, profile, 0);
		return instance.send_command(1, payload);
	},
	send_get_line_obj: function() {
		return instance.send_command(2);
	},
	send_config_down: function() {
		return instance.send_command(3);
	},
	send_send_get_channel_stats: function() {
		return instance.send_command(4);
	},
	send_atm_link_add: function(enable, vpi, vci, encap, type, vid, vlan) {
		let payload = pack(">BBHIIIBBHBHB", 1, vpi, vci, 0, 0, 0, encap, type, vlan, true, vid, 0);
		return instance.send_command(5, payload);
	},
	send_link_del: function(ptm, vlan) {
		let payload = pack(">HB", vlan, 3);
		return instance.send_command(ptm ? 16 : 6, payload);
	},
	send_link_ptm_link_add: function(enable, vid, vlan) {
		let payload = pack(">BHHBH", enable, vid, 0, 0, vlan);
		return instance.send_command(15, payload);
	},

	reload: function(startup) {
		print("loading config\n");
		let ctx = uci.cursor();
		if (!ctx)
			return false;
		let v = ctx.get_all('network', 'dsl');
		if (!v)
			return false;

		let load = function(key, map) {
			if (!(key in v))
				return false;
			if (map && !(v[key] in map)) {
				printf("ignoring invalid value %s for config %s\n", v[key], key);
				return false;
			}

			let nv;
			if (type(instance.config[key]) == "bool")
				nv = v[key] in [ "true", "1" ] ? true : false;
			else if (map)
				nv = map[v[key]];
			else
				nv = int(v[key]);

			if (nv != instance.config[key]) {
				printf("config changed: %s: %s -> %s\n", key, instance.config[key], nv);
				instance.config[key] = nv;
				return true;
			}
			return false;
		};

		let need_reconf = startup | load("bitswap") | load("sra");
		let need_relink = load("vid") | load("vpi") | load("vci") |
			load("encap", CONFIG_ENCAP) | load("link", CONFIG_LINK);

		if (length(instance.line) < 1)
			return true;

		if (need_reconf) {
			uloop.timer(1, () => {
				print("sending config to remote\n");
				instance.send_config_up(MODULATION_AUTO, ANNEX_AUTO,
					instance.config.bitswap, instance.config.sra, PROFILES_MASK);
			});
		} else if (need_relink) {
			print("re-establishing remote link\n");
			instance.line = [];
		}

		return true;
	},

	resync: function() {
		instance.send_config_down();
		// autodetect modulation and annex, allow all profiles
		// toggle bitswap to force a remote config change
		instance.send_config_up(MODULATION_AUTO, ANNEX_AUTO,
			!instance.config.bitswap, instance.config.sra, PROFILES_MASK);
		instance.send_config_up(MODULATION_AUTO, ANNEX_AUTO,
			instance.config.bitswap, instance.config.sra, PROFILES_MASK);
	},

	get_metrics: function() {
		let metrics = {
			...instance.metrics,
			up: instance.is_up(),
			state_num: STATE[instance.line[1]][0],
			state: STATE[instance.line[1]][1],
		};

		if (!metrics.up)
			return metrics;

		let standard = MODULATION[instance.line[2]], profile;
		for (let i = PROFILES_TOP, j = 0; i > 0; i >>= 1, j++)
			if (instance.line[18] & i) {
				profile = PROFILES[j];
				break;
			}
		let mode = standard[1];
		if (profile)
			mode += ", Profile " + profile;
		mode = standard[0] + " (" + mode + ")";

		// TODO instance.stats
		return {
			...metrics,
			standard: standard[0],
			profile: profile,
			mode: mode,
			annex: ANNEX[instance.line[4]],
			uptime: instance.line[19],
			downstream: {
				data_rate: instance.line[5] * 1000,
				attndr: instance.line[7] * 1000,
				snr: instance.line[9] / 10.0,
				satn: instance.line[11] / 10.0, // TODO or latn?
				actatp: instance.line[13] / 10.0,
			},
			upstream: {
				data_rate: instance.line[6] * 1000,
				attndr: instance.line[8] * 1000,
				snr: instance.line[10] / 10.0,
				satn: instance.line[12] / 10.0, // TODO or latn?
				actatp: instance.line[14] / 10.0,
			},
		};
	},
};
proto(client, app);

if (!client.run("lan0")) {
	if (instance.error)
		print("exiting: ", instance.error, "\n");
	return 1;
}

return 0;
