#!/bin/sh
# Actualiza registros A de Cloudflare con la IP pública de salida actual (la WAN activa).
. /data/cf-ddns/cf-ddns.conf
API="https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID/dns_records"
STATE=/tmp/cf-ddns.last_ip   # en /tmp a propósito: tras un reboot se re-sincroniza

ip=$(curl -fsS -4 --max-time 10 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')
echo "$ip" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || ip=$(curl -fsS -4 --max-time 10 https://api.ipify.org 2>/dev/null)
echo "$ip" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || { logger -t cf-ddns "no pude obtener la IP publica"; exit 1; }

[ "$ip" = "$(cat "$STATE" 2>/dev/null)" ] && exit 0

ok=1
for name in $RECORDS; do
  id=$(curl -fsS --max-time 15 -H "Authorization: Bearer $CF_TOKEN" "$API?type=A&name=$name" \
       | grep -o '"id":"[0-9a-f]*"' | head -1 | cut -d'"' -f4)
  [ -n "$id" ] && curl -fsS --max-time 15 -X PATCH -H "Authorization: Bearer $CF_TOKEN" \
       -H "Content-Type: application/json" --data "{\"content\":\"$ip\"}" "$API/$id" >/dev/null \
    || { ok=0; logger -t cf-ddns "fallo al actualizar $name"; }
done

[ $ok = 1 ] && echo "$ip" > "$STATE" && logger -t cf-ddns "registros -> $ip"
