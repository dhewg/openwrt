# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=xdsl
PKG_VERSION:=2026.11.25
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=Andre Heider <a.heider@gmail.com>

include $(INCLUDE_DIR)/package.mk

Build/Compile=

define Package/xdsl-common
  SECTION:=net
  CATEGORY:=Network
  TITLE:=EcoNet xDSL shared code
  DEPENDS:=\
	+ucode-mod-fs \
	+ucode-mod-rtnl \
	+ucode-mod-socket \
	+ucode-mod-struct \
	+ucode-mod-uloop
  PKGARCH:=all
endef

define Package/xdsl-common/install
	$(INSTALL_DIR) $(1)/usr/share/ucode
	$(INSTALL_BIN) ./files/xdsl.uc $(1)/usr/share/ucode/
endef

define Package/xdslc
  SECTION:=net
  CATEGORY:=Network
  TITLE:=EcoNet xDSL client
  DEPENDS+=\
	+xdsl-common \
	+ucode-mod-uci \
	+ucode-mod-ubus
  PROVIDES:=ltq-dsl-app
endef

define Package/xdslc/description
  Configures the EcoNet xDSL board over Ethernet.
endef

define Package/xdslc/install
	$(INSTALL_DIR) $(1)/sbin
	$(INSTALL_BIN) ./files/xdslc.uc $(1)/sbin/xdslc
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/init.xdslc $(1)/etc/init.d/xdslc
	$(INSTALL_DIR) $(1)/etc/hotplug.d/dsl
	$(INSTALL_BIN) ./files/led.sh $(1)/etc/hotplug.d/dsl/
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/defaults.xdslc $(1)/etc/uci-defaults/xdslc
endef

$(eval $(call BuildPackage,xdsl-common))
$(eval $(call BuildPackage,xdslc))
