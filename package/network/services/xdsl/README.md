# TP-Link VX830v - xDSL client/server daemons

## xdsl.uc

A WIP framework for a potential replacement for the vendor `remote_board` - for *both sides*.

Written in `ucode`, implementing the vendor 0x88b5 protocol.

## xdslc.uc

Uses the `xdsl.uc` framework to provide a client for the arm64 side.

It can talk to an unmodified vendor firmware on the econet side.

WIP, but it's able to establish a connection. Tested on VDSL.

It can talk to the vendor `remote_board` as well as the server below.

## xdsls.uc

Uses the `xdsl.uc` framwork to provide a server for the econet side.

It reimplements the vendor daemon `remote_board` and the vendor tool `smuxctl` (so it doesn't rely on external non-standard tools).

WIP, but it's able to establish a connection. Tested on VDSL.

Example:
- econet side
  ```
  $ ./xdsls.uc
  xdsl server started on interface xdsl-mgmt
  server metrics = {
          "hardware_version": "T14.F7_0.0",
          "firmware_version": "5.12.30.0_B_A60901"
  }
  executing tcci command: wan adsl opencmd multimode
  executing tcci command: wan ghs set profile manual 1 1 1 1 1 1 1 1 1
  executing tcci command: wan ghs set annex auto
  executing tcci command: wan adsl reset
  executing tcci command: wan dmt aoc bitswap off off
  executing tcci command: wan dmt2 set olr 2
  executing tcci command: wan adsl open
  TODO atm_link_del: vlan=2000 delete=true
  sending server metrics
  adding ptm link
  executing tcci command: sys memwl bfb00070 2
  creating smux nas8_0 for vid 7
  creating vlan 2000 on interface eth0.1: eth0.1.2000
  creating bridge br2
  ptm link added
  ```

- arm64 side
  ```
  $ ./xdslc.uc
  xdsl client started on interface xdsl-mgmt
  loading config
  config changed: vid: 0 -> 7
  atm_link_del: remote error: 255
  link state change: ? => DOWN
  remote is now reachable
  server metrics = {
      "hardware_version": "T14.F7_0.0",
      "firmware_version": "5.12.30.0_B_A60901"
  }
  link state change: DOWN => HANDSHAKE
  link state change: HANDSHAKE => TRAINING
  link state change: TRAINING => UP
  modulation is G.993.2 (VDSL2), creating remote ptm link
  remote ptm link established, creating local vlan
  creating vlan 2000 on interface lan0: dsl0
  daemon.notice netifd: Interface 'dsl0' has link connectivity
  daemon.notice pppd: Connect: pppoe-dsl0 <--> dsl0
  daemon.notice netifd: Network device 'pppoe-dsl0' link is up
  ```

## xdsls-vendor.uc

Uses the `xdsl.uc` framwork to provide a minimal server for the econet side.

It can run next to the vendor `remote_board` daemon. Currently it logs incoming client commands and provides one additional opcode for testing purposes:
- `32`, get server side metrics

Example:
- econet side
  ```
  $ ./xdsls-vendor.uc
  xdsl server started on interface eth0.1.500)
  server metrics = {
          "hardware_version": "T14.F7_0.0",
          "firmware_version": "5.12.30.0_A_A60901"
  }
  ptm_link_del: vlan=2000 delete=true
  atm_link_del: vlan=2000 delete=true
  ptm_link_add: enable=true vid=7 priority=0 vlan=2000
  ```

- arm64 side
  ```
  $ ./xdslc.uc
  xdsl client started on interface lan0.500)
  server metrics = {
    "hardware_version": "T14.F7_0.0",
    "firmware_version": "5.12.30.0_A_A60901"
  }
  link state change: (null) -> Silent
  link state change: Silent -> Training
  link state change: Training -> Showtime with TC-Layer sync
  modulation is G.993.2 (VDSL2), creating remote ptm link
  remote ptm link established, creating local vlan
  creating vlan 2000 on interface lan0
  ```

  ```
  $ ubus call xdsl metrics
  {
      "chipset": "EcoNet EN75xx",
      "hardware_version": "T14.F7_0.0",
      "firmware_version": "5.12.30.0_B_A60901",
      "up": true,
      "state_num": 7,
      "state": "Showtime with TC-Layer sync",
      "standard": "G.993.2",
      "profile": "17b",
      "mode": "G.993.2 (VDSL2, Profile 17b)",
      "annex": "A",
      "uptime": 166,
      "downstream": {
          "data_rate": 109998000,
          "attndr": 142611000,
          "snr": 12.199999999999999,
          "satn": 6.5999999999999996,
          "actatp": 11
      },
      "upstream": {
          "data_rate": 36998000,
          "attndr": 48614000,
          "snr": 13,
          "satn": 0,
          "actatp": 429496728.89999998
      }
  }
  ```

WIP, expect bugs.
