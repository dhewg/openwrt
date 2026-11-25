#!/bin/sh

. /lib/functions.sh
. /lib/functions/leds.sh

config_load system
config_get led led_dsl sysfs

[ -n "$led" ] || exit 0

case "$1" in
	"handshake")  led_timer "$led" 500 500 ;;
	"training")   led_timer "$led" 200 200 ;;
	"up")         led_on "$led" ;;
	*)            led_off "$led" ;;
esac
