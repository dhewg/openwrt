#!/bin/sh

[ "$DSL_NOTIFICATION_TYPE" = "DSL_INTERFACE_STATUS" ] || exit 0

. /lib/functions.sh
. /lib/functions/leds.sh

config_load system
config_get led led_dsl sysfs

[ -n "$led" ] || exit 0

case "$DSL_INTERFACE_STATUS" in
	"HANDSHAKE")  led_timer "$led" 500 500 ;;
	"TRAINING")   led_timer "$led" 200 200 ;;
	"UP")         led_on "$led" ;;
	*)            led_off "$led" ;;
esac
