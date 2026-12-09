#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +
#添加编译日期标识
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改默认WIFI账号密码
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
ROUTER_TOOL="./package/emortal/luci-app-router-tool/root/etc/config/router-tool"
for file in "$ROUTER_TOOL" "$WIFI_UC"; do
	[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$file"
done

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#首次启动自动启用默认主题
THEME_DEFAULTS="./package/base-files/files/etc/uci-defaults/99-luci-theme-$WRT_THEME"
mkdir -p "$(dirname "$THEME_DEFAULTS")"
cat > "$THEME_DEFAULTS" <<EOF
#!/bin/sh
uci -q set luci.main.mediaurlbase=/luci-static/$WRT_THEME
uci -q commit luci
exit 0
EOF
chmod +x "$THEME_DEFAULTS"

#参考 ZqinKing/wrt_release 的机型无线映射，并在 mac80211.uc 创建 radio 时立即应用：
#雅典娜 radio0=5.8G(149/HE80)、radio1=2.4G(1/HE20)、radio2=5.2G(44/HE160)
#亚瑟   radio0=5.8G(149/HE80)、radio1=2.4G(1/HE20)
WIFI_DEFAULTS="./package/base-files/files/usr/libexec/992_set-wifi-uci.sh"
mkdir -p "$(dirname "$WIFI_DEFAULTS")"
cat > "$WIFI_DEFAULTS" <<'EOF'
#!/bin/sh

hotplug_mode=0
created=""
if [ "${1:-}" = "--hotplug" ]; then
	hotplug_mode=1
	shift
	created="$*"
fi

board=$(cat /tmp/sysinfo/board_name 2>/dev/null)

radio_created() {
	[ -z "$created" ] && return 0
	for r in $created; do
		[ "$r" = "$1" ] && return 0
	done
	return 1
}

set_radio() {
	radio=$1
	channel=$2
	htmode=$3
	ssid=$4
	[ "$(uci -q get wireless.$radio.type)" = "mac80211" ] || return 0
	radio_created "$radio" || return 0
	uci -q delete wireless.$radio.channels
	uci -q delete wireless.$radio.auto_htmode
	uci -q set wireless.$radio.channel="$channel"
	uci -q set wireless.$radio.htmode="$htmode"
	uci -q set wireless.$radio.country='CN'
	uci -q set wireless.$radio.disabled='0'
	uci -q set wireless.$radio.cell_density='0'
	uci -q set wireless.default_$radio.ssid="$ssid"
	uci -q set wireless.default_$radio.encryption='psk2+ccmp'
	uci -q set wireless.default_$radio.key='@WORD@'
	changed=1
}

case "$board" in
jdcloud,re-cs-02)
	set_radio radio0 149 HE80 '@SSID@-5.8G'
	set_radio radio1 1 HE20 '@SSID@-2.4G'
	set_radio radio2 44 HE160 '@SSID@-5.2G'
	;;
jdcloud,re-ss-01)
	set_radio radio0 149 HE80 '@SSID@-5.8G'
	set_radio radio1 1 HE20 '@SSID@-2.4G'
	;;
esac

[ "$changed" = "1" ] && uci -q commit wireless
exit 0
EOF
sed -i "s/@SSID@/$WRT_SSID/g; s/@WORD@/$WRT_WORD/g" "$WIFI_DEFAULTS"
chmod +x "$WIFI_DEFAULTS"

#让 mac80211.uc 在创建 radio 后立即调用上面的脚本（修复 hotplug 时机与 SSID 命名）
MAC80211_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if ! grep -q "992_set-wifi-uci.sh" "$MAC80211_UC"; then
	patch -p1 --batch --forward <<'PATCH'
--- a/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc
+++ b/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc
@@ -65,7 +65,7 @@
 	let live_plan = stat('/usr/share/schema/wireless.wifi-device.json');
 
 	let idx = 0;
-	let commit;
+	let created = [];
 
 	let path = '/etc/config/wireless';
 	let cfg = uci.cursor();
@@ -205,11 +205,11 @@
 				key: defaults?.key || (ap_defaults && preset ? preset.key : '12345678'), disabled: needs_country ? '1' : '0'
 			});
 			config[name] = {};
-			commit = true;
+			push(created, name);
 		}
 	}
 
-	if (commit) {
+	if (length(created)) {
 		let previously_pending = stat(notify_file);
 		if (!previously_pending && !open(notify_file, 'a')?.close())
 			die('Cannot record pending wireless configuration notification');
@@ -218,6 +218,11 @@
 				unlink(notify_file);
 			die('Cannot commit newly discovered wireless configuration');
 		}
+		let cmd = [ '/usr/libexec/992_set-wifi-uci.sh', '--hotplug' ];
+		push(cmd, ...created);
+		let rc = system(cmd);
+		if (rc != 0)
+			warn(`Failed to apply local Wi-Fi defaults (exit ${rc})\n`);
 	}
 
 	return 0;
PATCH
fi
grep -q "992_set-wifi-uci.sh" "$MAC80211_UC" || { echo "mac80211 early wifi defaults patch failed"; exit 1; }

#禁用 opkg 源签名检查（构建期签名需保留，否则 apk 无法组装镜像）
sed -i '/^CONFIG_SIGNATURE_CHECK=/d; /^# CONFIG_SIGNATURE_CHECK is not set$/d' ./.config
echo "# CONFIG_SIGNATURE_CHECK is not set" >> ./.config

#APK全局允许安装未签名软件包
APK_CONFIG="./package/base-files/files/etc/apk/config"
mkdir -p "$(dirname "$APK_CONFIG")"
grep -qxF 'allow-untrusted' "$APK_CONFIG" 2>/dev/null || echo 'allow-untrusted' >> "$APK_CONFIG"

#OPKG移除签名检查
OPKG_CONF="./package/system/opkg/files/opkg.conf"
if [ -f "$OPKG_CONF" ]; then
	sed -i '/check_signature/d' "$OPKG_CONF"
fi

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "$WRT_WIFI" == "WIFI-NO" ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi
