# TP-Link VX830v - xDSL board (EcoNet EN751627) dumping ground

## rootfs.patch.xz

A git binary patch against the extracted vendor squashfs containing:
- A busybox replacement
- startup script `rcS` modifications
  - add address `192.168.1.1/30` to `eth0.1` so it's reachable
    - configure `lan0` on the arm side as `192.168.1.2/30`
  - start `telnetd` for remote login
  - start `tftpd` in `/tmp/tftp` for remote file transfers
- `ucode` interpreter, selected modules and its dependencies

To apply:
- `cd` into the vanilla extracted vendor squashfs directory
- run `xzcat /somedir/rootfs.patch.xz | git apply -p2`

See also https://github.com/dhewg/linux-stable/tree/vx830v_xdsl?tab=readme-ov-file#readme-ov-file

## ucode framework for replacing the vendor `remote_board` - on *both sides*

See https://github.com/dhewg/openwrt/tree/vx830v/package/network/services/xdsl#readme
