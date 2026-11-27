# cf-ddns para UDM-SE (UniFi OS)

DDNS con Cloudflare que sigue a la **WAN activa** en consolas UniFi con multi-WAN en modo failover.

El DDNS nativo de UniFi está atado a una interfaz. Cuando hay failover, el dominio queda apuntando a la WAN caída. Este script pregunta "¿con qué IP salgo a internet ahora?" y actualiza Cloudflare con esa IP. Funciona aunque haya un módem haciendo NAT o CGNAT delante del UDM.

## Cómo funciona

- Un timer de systemd ejecuta `cf-ddns.sh` cada minuto.
- El script obtiene la IP pública de salida desde `https://1.1.1.1/cdn-cgi/trace`. Si falla, usa `https://api.ipify.org` como respaldo.
- Si la IP no cambió desde la última vez, no hace nada y no llama a la API de Cloudflare.
- Si cambió, actualiza por API (`PATCH`) cada registro A configurado.
- La última IP se guarda en `/tmp`, así que después de un reboot vuelve a sincronizar.
- Escribe en el log del sistema con la etiqueta `cf-ddns`.

Solo usa `sh`, `curl` y `logger`, que ya vienen en UniFi OS. No instala paquetes ni contenedores y no toca la configuración de UniFi ni iptables.

## Archivos

| Archivo | Ubicación en el UDM | Para qué |
|---|---|---|
| `cf-ddns.sh` | `/data/cf-ddns/` | El script que actualiza Cloudflare |
| `cf-ddns.conf` | `/data/cf-ddns/` | Token, Zone ID y registros de **cada cliente** |
| `install.sh` | `/data/cf-ddns/` | Crea y activa el servicio y el timer de systemd. Se puede ejecutar varias veces |

`/data` sobrevive a reinicios y a actualizaciones de firmware.

> ⚠️ `cf-ddns.conf` en la raíz es solo una plantilla. **Nunca pongas un token real ahí.** Las configuraciones reales van en `clientes/` (ver abajo).

### Carpeta `clientes/` (solo local)

`clientes/` está en `.gitignore`: lo que pongas ahí **nunca se sube a GitHub**. Usa una subcarpeta por cliente:

```
clientes/
  ejemplo/cf-ddns.conf
  cliente1/cf-ddns.conf
  cliente2/cf-ddns.conf
```

Si clonas el repo en otra PC, `clientes/` no viene. Créala y copia ahí las configuraciones a mano.

> ⚠️ Si el repo está dentro de OneDrive, `clientes/` también se sincroniza con OneDrive. No va a GitHub, pero sí sale de tu PC.

## Preparación en Cloudflare (una vez por cliente)

1. **Crea el registro A** en la zona, por ejemplo `cliente1.midominio.com`:
   - Proxy: **DNS only** (nube gris).
   - TTL: **1 min**.
   - IP: cualquiera; el script la corrige.
2. **Crea un API Token** en *My Profile → API Tokens → Create Token → Custom token*:
   - Permisos: **Zone → DNS → Edit**.
   - Zone Resources: **Include → Specific zone →** la zona del cliente.
   - No uses la Global API Key.
3. **Copia el Zone ID**. Está en la página *Overview* de la zona, en la columna derecha.

## Configuración

Copia `clientes/ejemplo` como `clientes/<cliente>` y edita su `cf-ddns.conf`:

```sh
CF_TOKEN="token_del_paso_2"
CF_ZONE_ID="zone_id_del_paso_3"
RECORDS="cliente1.midominio.com"          # varios: separados por espacio
```

## Instalación en el UDM

Antes de empezar, habilita SSH en el UDM: *Settings → Control Plane → Console → SSH*, con usuario `root`.

Desde PowerShell, en la raíz del repo (cambia `cliente1` por la carpeta del cliente):

```powershell
ssh root@IP_UDM "mkdir -p /data/cf-ddns"
```

```powershell
scp cf-ddns.sh install.sh clientes\cliente1\cf-ddns.conf root@IP_UDM:/data/cf-ddns/
```

```powershell
ssh root@IP_UDM "sh /data/cf-ddns/install.sh"
```

Al terminar, `install.sh` muestra las últimas líneas del log. Deberías ver algo como `registros -> aaa.bbb.ccc.ddd`.

> Si los archivos se editaron en Windows, revisa que tengan fin de línea **LF** y no CRLF. En VS Code, la esquina inferior derecha debe decir "LF". Con CRLF, el script falla en el UDM.

## Verificación

En el UDM:

```sh
systemctl status cf-ddns.timer                       # debe decir "active (waiting)"
journalctl -t cf-ddns -n 20 --no-pager               # historial de cambios y errores
sh /data/cf-ddns/cf-ddns.sh                          # ejecución manual
rm /tmp/cf-ddns.last_ip && sh /data/cf-ddns/cf-ddns.sh   # forzar una actualización
```

Desde cualquier PC, para ver qué IP tiene publicada el registro:

```powershell
nslookup cliente1.midominio.com 1.1.1.1
```

### Probar el failover

1. Desconecta la WAN principal.
2. Espera a que UniFi haga el failover y a que corra el timer, como máximo 1 minuto.
3. Revisa `journalctl -t cf-ddns`. Debe aparecer la IP de la WAN de respaldo.
4. Reconecta la WAN principal. Debe volver a la IP original.

## Después de una actualización de firmware

`/data` se conserva, pero `/etc/systemd/system` puede volver a su estado original y perder el timer. Revisa:

```sh
systemctl status cf-ddns.timer
```

Si dice que no existe (`could not be found`), reinstálalo:

```sh
sh /data/cf-ddns/install.sh
```

## Desinstalar

```sh
systemctl disable --now cf-ddns.timer
rm -f /etc/systemd/system/cf-ddns.service /etc/systemd/system/cf-ddns.timer
systemctl daemon-reload
rm -rf /data/cf-ddns /tmp/cf-ddns.last_ip
```

## Limitaciones

- **Solo modo failover.** En modo load balance, la IP de salida va cambiando y el registro DNS cambiaría con ella.
- **Solo IPv4** (registros A). No maneja AAAA.
- **El registro debe existir antes.** El script no crea registros, solo los actualiza.
- **El caché no detecta cambios manuales.** Si alguien cambia el registro a mano en Cloudflare, el script no lo nota hasta que cambie la IP o se reinicie el UDM. Para forzarlo, borra `/tmp/cf-ddns.last_ip`.

## Solución de problemas

| Mensaje en el log | Causa probable |
|---|---|
| `no pude obtener la IP publica` | Sin salida a internet o DNS caído en el UDM |
| `fallo al actualizar <nombre>` | Token sin permiso sobre esa zona, Zone ID incorrecto o el registro A no existe |
| Nada en el log | El timer no está activo; revisa `systemctl status cf-ddns.timer` |
