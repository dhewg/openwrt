TRX_ENDIAN := be

define Device/tplink-vx830v-xdsl
  DEVICE_VENDOR := TP-Link
  DEVICE_MODEL := VX830V xDSL
  DEVICE_DTS := en751627-tplink-vx830v-xdsl
  IMAGES := tclinux.trx
  IMAGE/tclinux.trx := append-kernel | lzma | tclinux-trx
endef
TARGET_DEVICES += tplink-vx830v-xdsl

define Device/zyxel_ex3301-t0
  DEVICE_VENDOR := Zyxel
  DEVICE_MODEL := EX3301-T0
  DEVICE_DTS := en751627_zyxel_ex3301-t0
  IMAGES := tclinux.trx
  IMAGE/tclinux.trx := append-kernel | lzma | tclinux-trx
  DEVICE_PACKAGES := kmod-usb3 kmod-mt7915e kmod-mt7915-firmware
endef
TARGET_DEVICES += zyxel_ex3301-t0
