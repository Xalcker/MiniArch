# MiniArch

Instaladores automatizados para crear kioskos de Arch Linux para juegos de ritmo:
YARG (Yet Another Rhythm Game), Clone Hero, RPCS3 y Rock Band 3 recompilado.

Repositorio oficial: [Xalcker/MiniArch](https://github.com/Xalcker/MiniArch).

## Caminos De Instalacion

MiniArch mantiene cinco caminos basados en Cage:

- `install-cage-yarg.sh`: camino recomendado para YARG. Instala Arch Linux,
  Cage, Wayland/XWayland, YARG, audio, Samba y la carpeta de canciones en un
  solo flujo.
- `install-cage-clonehero.sh`: camino equivalente para Clone Hero. Instala
  Arch Linux, Cage, Wayland/XWayland, Clone Hero, audio, Samba y la carpeta de
  canciones en un solo flujo.
- `install-cage-rpcs3.sh`: camino para jugar Rock Band 3 (o cualquier juego de
  PS3) con el emulador RPCS3. Instala Arch Linux, Cage, RPCS3 (AppImage
  extraido a `/opt/RPCS3`), audio, Samba y la carpeta de juegos. Despues de
  configurar el emulador una vez, arranca solo el juego.
- `install-cage-rb3-recomp.sh`: camino para jugar Rock Band 3 (Xbox 360) recompilado
  con ReXGlue, sin emulador. Deja el equipo listo para recibir por SMB o SSH el
  ejecutable compilado en otra PC y los archivos de tu copia del juego.
- `install-cage-kiosk.sh`: camino minimalista. Instala Arch Linux, Cage y
  `foot` solamente, util como base de kiosko o terminal de mantenimiento.

En corto:

```text
Recomendado: install-cage-yarg.sh
Clone Hero:  install-cage-clonehero.sh
RPCS3:       install-cage-rpcs3.sh (Rock Band 3 via emulador)
RB3 recomp:  install-cage-rb3-recomp.sh (Rock Band 3 recompilado)
Minimal:     install-cage-kiosk.sh
```

Cage es ideal para un equipo dedicado: ejecuta una sola aplicacion fullscreen y
reduce la superficie de escritorio. El instalador tambien habilita XWayland para
compatibilidad con builds de YARG que lo necesiten.

## Estado Actual

`install-cage-yarg.sh` es un orquestador modular. Reutiliza los modulos
compartidos de `lib/` y mueve lo especifico a:

- `lib/kiosk_runtime.sh`: prologo del wrapper, menu de mantenimiento y servicio
  systemd `cage-kiosk.service` compartidos por los kioscos con juego.
- `lib/cage.sh`: sistema base Cage, usuario y wrapper
  `/usr/local/bin/run-yarg.sh`.
- `lib/yarg.sh`: descarga de YARG stable, stable-latest o nightly, settings
  iniciales, Samba, rendimiento y updater.
- `lib/clonehero.sh`: descarga de Clone Hero desde GitHub, carpeta compartida
  de canciones, Samba, updater y wrapper `/usr/local/bin/run-clonehero.sh`.
- `lib/rpcs3.sh`: descarga y extraccion del AppImage de RPCS3, firmware, carpeta
  de juegos, Samba, updater, menu de mantenimiento y wrapper
  `/usr/local/bin/run-rpcs3.sh` (arranque directo del juego).
- `lib/rb3_recomp.sh`: carpeta compartida, comando `rb3-recomp` (valida, activa,
  revierte y abre el juego recompilado), menu y wrapper
  `/usr/local/bin/run-rb3-recomp.sh`.
- `lib/rb3_recomp_ajustes.py`: menus de jugadores, perfiles, MIDI, microfonos y volumen de
  Rock Band 3 recompilado (`/usr/local/bin/rb3-recomp-ajustes`).

`install-cage-kiosk.sh` conserva el particionado, GRUB, Plymouth opcional,
red y limpieza del instalador, pero arranca directamente `foot` dentro de Cage.

## Caracteristicas

### Compartidas

- Instalacion automatizada desde el live ISO de Arch Linux.
- Validacion de entorno, red, disco y passwords.
- Confirmacion antes de destruir particiones existentes.
- El disco del ISO live nunca es un destino valido; antes de particionar se
  limpian swap, montajes, LVM/RAID y firmas previas.
- Particionado GPT/UEFI (tamanos ajustables con `ESP_SIZE`, `ROOT_SIZE` y
  `SWAP_SIZE`):
  - ESP FAT32 en `/boot`.
  - Root ext4 en `/`.
  - Swap en disco (respaldo de zram, prioridad 10).
  - Home ext4 en `/home`.
- GRUB UEFI con arranque silencioso.
- Plymouth opcional.
- PipeWire, WirePlumber, PipeWire Pulse, PipeWire ALSA, codecs y Bluetooth.
- `/etc/asound.conf` apuntando ALSA default a PipeWire.
- Limpieza automatica de montajes y swap si la instalacion falla.

### Cage/YARG

`install-cage-yarg.sh` instala y configura:

- Cage como compositor de kiosko.
- Wayland y XWayland.
- Mesa, Vulkan Intel/AMD y NVIDIA opcional.
- DBus de sesion para el wrapper de YARG.
- PipeWire iniciado en orden: `pipewire`, `wireplumber`, `pipewire-pulse`.
- YARG en `/opt/YARG`.
- Perfil persistente en `YARG_PERSISTENT_DATA_DIR`.
- Carpeta de canciones fija en `YARG_SONGS_DIR`.
- Enlace `/opt/YARG/Songs` apuntando a `YARG_SONGS_DIR`.
- Share Samba `YARG-Songs`.
- Usuario Samba para el usuario kiosko.
- Reglas HID para instrumentos `hidraw`.
- Dependencias multilib de YARG.
- Limites de tiempo real, `cpupower` en performance y zram (swap comprimido en RAM,
  `vm.swappiness=100`; con `ZRAM_ENABLED=false` queda en `vm.swappiness=10`).
- Updater `/usr/local/bin/update-yarg`.
- Servicio `cage-kiosk.service`.

### Cage/Clone Hero

`install-cage-clonehero.sh` instala y configura:

- Cage como compositor de kiosko.
- Wayland y XWayland.
- Mesa, Vulkan Intel/AMD y NVIDIA opcional.
- DBus de sesion para el wrapper de Clone Hero.
- PipeWire iniciado en orden: `pipewire`, `wireplumber`, `pipewire-pulse`.
- Clone Hero en `/opt/CloneHero`.
- Perfil persistente en `CLONEHERO_DATA_DIR`.
- Carpeta de canciones fija en `CLONEHERO_SONGS_DIR`.
- Enlace `/home/kiosk/Songs` apuntando a la carpeta de canciones.
- Share Samba `CloneHero-Songs`.
- Usuario Samba para el usuario kiosko.
- Reglas HID para instrumentos `hidraw`.
- Updater `/usr/local/bin/update-clonehero`.
- Descargador `/home/kiosk/download-clonehero-songs.sh` usando `links.csv`.
- Servicio `cage-kiosk.service`.

### Cage/RPCS3

`install-cage-rpcs3.sh` instala y configura:

- Cage como compositor de kiosko.
- Wayland y XWayland.
- Mesa, Vulkan Intel/AMD y NVIDIA opcional.
- RPCS3 en `/opt/RPCS3` (AppImage extraido, no necesita FUSE).
- Firmware oficial de PS3 descargado en `/home/kiosk/PS3UPDAT.PUP`.
- Carpeta de juegos `RPCS3_GAMES_DIR` (por defecto `/home/kiosk/Games`).
- Share Samba `RPCS3-Games`.
- Reglas HID para instrumentos `hidraw`, `libusb` y `libevdev`. El camino RPCS3 agrega
  `70-rpcs3-usb.rules` (`uaccess` sobre dispositivos USB), porque RPCS3 abre los
  instrumentos por libusb y sin ese permiso falla con `Unable to open ... device`.
- `vm.max_map_count` alto, limites de tiempo real y `cpupower` en performance.
- Updater `/usr/local/bin/update-rpcs3`.
- `/usr/local/bin/install-rb3dx` (opciones de RB3DX del menu de mantenimiento).
- Servicio `cage-kiosk.service` y wrapper `/usr/local/bin/run-rpcs3.sh`.

Requiere un disco de al menos 32 GB (`RPCS3_MIN_DISK_GB`): el juego y la cache
de shaders no caben en el `/home` de un disco de 16 GB.

### Cage/Rock Band 3 recompilado

`install-cage-rb3-recomp.sh` instala y configura:

- Cage, Wayland/XWayland, Mesa, Vulkan Intel/AMD y NVIDIA opcional.
- PipeWire, reglas HID, limites de tiempo real, `cpupower` y zram.
- SSH habilitado por defecto y share Samba `RB3-Recomp` con password.
- Comando `/usr/local/bin/rb3-recomp`, menu de mantenimiento
  (`/usr/local/bin/kiosk-menu.sh`), wrapper `/usr/local/bin/run-rb3-recomp.sh` y
  servicio `cage-kiosk.service`.
- `/usr/local/bin/update-rb3-recomp`: activa lo copiado en `nuevo`; lo usa el menu.

No instala compiladores ni descarga el juego.

### Cage/foot

`install-cage-kiosk.sh` instala:

- Cage como compositor de kiosko.
- `foot` como aplicacion unica.
- Servicio `cage-kiosk.service`.
- SSH opcional (`ENABLE_SSH`).
- Plymouth opcional (`ENABLE_PLYMOUTH`).

Sin `.env` usa el mismo modo asistido que YARG y Clone Hero: pregunta usuario,
passwords, hostname, zona horaria, SSH y Plymouth. Con `.env` solo pregunta lo
que falte.

No incluye, a diferencia de los caminos con juego:

- Audio (PipeWire, firmware de audio) ni Bluetooth.
- Cursor personalizado (`CURSOR_PATH` no se usa).
- zram, Samba, menu de mantenimiento ni atajo de salida.

## Requisitos

- Arch Linux ISO actual.
- Maquina fisica o VM con UEFI habilitado.
- Disco de al menos 32 GB en las rutas con juego (`YARG_MIN_DISK_GB`,
  `CLONEHERO_MIN_DISK_GB`, `RPCS3_MIN_DISK_GB` y `RB3_RECOMP_MIN_DISK_GB`);
  `install-cage-kiosk.sh` pide 16 GB.
  Esquema por defecto: ESP 512 MiB, root 8 GiB, swap 2 GiB y `/home` con el
  resto. En un disco de 16 GB `/home` queda de ~5.5 GB, en 32 GB de ~21.5 GB y
  en 128 GB de ~117.5 GB. Ajustable con `ESP_SIZE`, `ROOT_SIZE` y `SWAP_SIZE`.
- 2 GB de RAM o mas.
- Conexion a internet durante la instalacion (cable, o WiFi con `iwctl`; ver
  "Conectarse a WiFi en el live").
- ImageMagick en el entorno live si vas a usar imagen personalizada de
  Plymouth.

En VM, habilita EFI/UEFI. En VirtualBox:

```text
Sistema -> Placa base -> Habilitar EFI
```

En Proxmox, SPICE puede servir para probar audio virtual. En hardware real,
PipeWire deberia usar la salida detectada por ALSA/WirePlumber.

## Instalacion

Arranca desde el ISO de Arch Linux y verifica red:

```bash
ping -c 3 archlinux.org
```

Si no tienes cable de red, conectate por WiFi como se explica a continuacion.

### Conectarse A WiFi En El Live (iwctl)

El ISO de Arch Linux trae `iwd` y su cliente `iwctl`. Con cable de red no hace
falta nada de esto: DHCP funciona solo.

1. Abre la consola interactiva y localiza tu tarjeta WiFi (normalmente `wlan0`):

   ```bash
   iwctl
   ```

   ```text
   [iwd]# device list
   [iwd]# station wlan0 scan
   [iwd]# station wlan0 get-networks
   [iwd]# station wlan0 connect "NombreDeTuRed"
   ```

   `connect` te pide la contrasena (no se muestra al escribirla). Sal con `exit`.
   Si el nombre de la red tiene espacios, ponlo entre comillas.

2. Comprueba que hay conexion antes de seguir:

   ```bash
   ping -c 3 archlinux.org
   ```

   Si tarda unos segundos en responder, espera: la direccion IP se asigna despues
   de asociarte a la red.

Forma corta, sin entrar a la consola (la contrasena queda en el historial de la
sesion live, que es temporal):

```bash
iwctl --passphrase "TuContrasena" station wlan0 connect "NombreDeTuRed"
```

Casos que se salen de lo normal:

| Situacion | Que hacer |
|---|---|
| `device list` no muestra nada | `rfkill list`; si dice `Soft blocked: yes`, `rfkill unblock wifi` |
| El dispositivo aparece apagado | `iwctl device wlan0 set-property Powered on` y, si hace falta, `iwctl adapter phy0 set-property Powered on` |
| Red oculta (sin SSID visible) | `iwctl station wlan0 connect-hidden "NombreDeTuRed"` |
| Ver el estado de la conexion | `iwctl station wlan0 show` |
| Redes empresariales (WPA Enterprise) | No se configuran con `connect`; necesitan un archivo de perfil de `iwd`. Usa cable o un hotspot del telefono. |
| El nombre de la interfaz no es `wlan0` | Usa el que muestre `iwctl device list` (por ejemplo `wlp2s0`) |

El live usa `iwd` y el sistema instalado NetworkManager, que no comparten perfiles.
Por eso el instalador **copia las redes que `iwd` guardo en el live
(`/var/lib/iwd`) al sistema instalado** como perfiles de NetworkManager
(`/etc/NetworkManager/system-connections/`, permisos 600), y el kiosko arranca ya
conectado. Con cable no hay nada que copiar. Se desactiva con `COPY_LIVE_WIFI=false`
(la contrasena queda guardada en el sistema instalado, como hace NetworkManager). Si
la red no se pudo copiar (por ejemplo, un nombre con `;` o `\`, o redes
empresariales), el WiFi se configura en el kiosko desde el menu de mantenimiento
con la opcion **2) Configurar WiFi**, o por consola con `nmtui` / `nmcli`.

Sin red en el primer arranque, los servicios que esperan `network-online.target`
(como `nmb`, el servicio de nombres de Samba) agotan su tiempo y quedan fallidos
hasta el siguiente arranque.

### Instalacion Manual

Clona el repositorio:

```bash
pacman -Sy git imagemagick
git clone https://github.com/Xalcker/MiniArch.git
cd MiniArch
```

Copia el ejemplo de configuracion si quieres una instalacion repetible:

```bash
cp .env.example .env
nano .env
```

Para Cage/YARG, `.env` es opcional. Si no existe, `install-cage-yarg.sh`
pregunta lo necesario en modo asistido: usuario, passwords, hostname, timezone,
red, disco, NVIDIA, canal/resolucion de YARG y menu de salida.

Si usas `.env`, define al menos:

```bash
DISK_DEVICE=ask
KIOSK_USER=kiosk
KIOSK_PASSWORD=una-contrasena-real
ROOT_PASSWORD=otra-contrasena-real
KIOSK_HOSTNAME=minikiosk
TIMEZONE=America/Phoenix
ENABLE_SSH=false
INSTALL_NVIDIA=false
ALLOW_INSECURE_DEFAULT_PASSWORD=false
ENABLE_PLYMOUTH=true
YARG_RELEASE_CHANNEL=ask
YARG_SONGS_DIR=/home/${KIOSK_USER}/Songs
YARG_PERSISTENT_DATA_DIR=/home/${KIOSK_USER}/.config/yarg-kiosk
YARG_RESOLUTION=ask
YARG_FORCE_SOFTWARE_RENDER=false
YARG_EXIT_MENU=always
```

### Formato del .env

El `.env` **no se ejecuta como script**: el instalador lo lee linea por linea
como `CLAVE=valor` y nunca evalua el valor (no hay sustitucion de comandos).

```bash
# Comentario
KIOSK_USER=kiosk                        # sin comillas: literal; " #" inicia un comentario
KIOSK_PASSWORD='pa$$w0rd&x;(y)!'        # comillas simples: totalmente literal (recomendado para passwords)
ROOT_PASSWORD="con \"comillas\" y \\"   # comillas dobles: admiten \\  \"  \$  \`
YARG_SONGS_DIR=/home/${KIOSK_USER}/Songs  # solo se expande ${NOMBRE} (con llaves)
```

- Un `$` suelto no se expande: `pa$$word` queda tal cual.
- Una linea que no sea `CLAVE=valor`, unas comillas sin cerrar o una variable
  reservada (`PATH`, `IFS`, `HOME`, `LD_PRELOAD`, ...) detienen la instalacion con
  el numero de linea del problema.
- Se aceptan finales de linea CRLF (por si editas el archivo en Windows).

Ejecuta el camino recomendado:

```bash
chmod +x install-cage-yarg.sh
./install-cage-yarg.sh
```

Clone Hero:

```bash
chmod +x install-cage-clonehero.sh
./install-cage-clonehero.sh
```

Rock Band 3 con RPCS3 (disco de al menos 32 GB):

```bash
chmod +x install-cage-rpcs3.sh
./install-cage-rpcs3.sh
```

Rock Band 3 recompilado (disco de al menos 32 GB):

```bash
chmod +x install-cage-rb3-recomp.sh
./install-cage-rb3-recomp.sh
```

Cage/foot minimal:

```bash
chmod +x install-cage-kiosk.sh
./install-cage-kiosk.sh
```

Advertencia: los instaladores destruyen el disco seleccionado. Con
`DISK_DEVICE=ask`, el instalador muestra un selector interactivo con los discos
detectados, marca USB/removibles y pide confirmar escribiendo `INSTALAR`.
Tambien acepta `instalar`.
Tambien puedes fijar `DISK_DEVICE` manualmente, por ejemplo `/dev/sda`,
`/dev/nvme0n1` o `/dev/vda`; aun asi el instalador mostrara el selector para
evitar errores antes de particionar.

Proteccion del disco: el selector **oculta el disco del que arrancaste el ISO**
(el USB de instalacion, detectado desde `/run/archiso/bootmnt`) y rechaza
escribirlo a mano o fijarlo en `.env`, incluidas sus particiones. Antes de
particionar, el instalador desactiva el swap y desmonta lo que este usando el
disco destino, detiene volumenes LVM/RAID heredados y borra las firmas
previas (`wipefs` y `sgdisk --zap-all`) para que firmas viejas no se reactiven
ni bloqueen `parted` o `mkfs`.

## Flujo De Cage/YARG

`install-cage-yarg.sh` ejecuta, en orden:

1. Carga `.env` si existe; si no existe, entra en modo asistido.
2. Pregunta valores faltantes o interactivos de la configuracion.
3. Muestra el selector de disco (sin el USB del ISO live) y confirma el destino.
4. Detecta la GPU NVIDIA y pregunta si `INSTALL_NVIDIA` esta vacio; en GPU
   anteriores a Turing omite el driver.
5. Pregunta por canal de YARG si `YARG_RELEASE_CHANNEL=ask`.
6. Pregunta por resolucion de YARG si `YARG_RESOLUTION=ask`.
7. Valida entorno live, passwords, assets opcionales, red, disco y esquema de
   particiones.
8. Resuelve el release mas reciente si se eligio `stable-latest` o `nightly`.
9. Libera y limpia el disco (swap, montajes, LVM/RAID, firmas), particiona,
   formatea y monta.
10. Instala Arch base, Cage, Wayland/XWayland, Samba, dbus y stack grafico.
11. Genera `fstab`.
12. Configura hostname, locale, root, GRUB, Plymouth y NVIDIA si aplica.
13. Instala audio, codecs y Bluetooth desde `lib/drivers.sh`.
14. Crea usuario kiosko y sudoers.
15. Habilita multilib y dependencias 32-bit de YARG.
16. Configura HID.
17. Descarga e instala YARG.
18. Crea `settings.json` con la carpeta fija de canciones.
19. Configura Samba.
20. Aplica optimizaciones de rendimiento.
21. Crea `update-yarg`, `run-yarg.sh` y `cage-kiosk.service`.
22. Configura red, target grafico y limpieza visual.
23. Desmonta particiones y desactiva swap.

## YARG Stable Y Nightly

`YARG_RELEASE_CHANNEL` acepta:

- `stable`: usa exactamente `YARG_URL`.
- `stable-latest`: consulta el ultimo release estable de `YARC-Official/YARG`.
- `nightly`: consulta el ultimo release de
  `YARC-Official/YARG-BleedingEdge`.
- `ask`: pregunta durante la instalacion.

El prompt actual es:

```text
Canal de YARG: stable fijo, stable-latest o nightly? [stable/stable-latest/nightly] (stable):
```

`sudo update-yarg` respeta el canal instalado. En `stable` usa `YARG_URL`; en
`stable-latest` consulta el latest estable; en `nightly` consulta el latest de
`YARG-BleedingEdge` antes de descargar.
Para cambiar de canal en una sola ejecucion: `sudo update-yarg --channel stable-latest`.
Si ya tienes la ultima version no descarga nada; `sudo update-yarg --force` la
reinstala igual. `update-clonehero` hace lo mismo (`--force` incluido).

## Uso Despues De Instalar Cage/YARG

Despues de reiniciar, systemd inicia:

```text
cage-kiosk.service
```

El servicio ejecuta:

```text
/usr/bin/dbus-run-session -- /usr/local/bin/run-yarg.sh
```

El wrapper:

- Aplica ajustes de render software si detecta VM.
- Valida DBus de sesion; normalmente ya viene creado por systemd mediante
  `dbus-run-session`.
- Exporta variables Wayland/Cage.
- Arranca PipeWire, WirePlumber y PipeWire Pulse en orden.
- Espera unos segundos a que exista un sink Pulse/PipeWire; si no aparece,
  lanza YARG de todos modos y deja el aviso en journal.
- Busca un binario ejecutable `YARG*` en `/opt/YARG`.
- Lanza YARG con `-persistent-data-path`.
- Al salir de YARG, abre un menu de mantenimiento en `foot`.
- Abre el menu de mantenimiento como fallback si no encuentra YARG.

El menu de mantenimiento permite:

- Configurar sonido con `pulsemixer`.
- Configurar WiFi con `nmtui` o `nmcli`.
- Ver direccion IP.
- Salir a una shell temporal.
- Volver a YARG.
- Actualizar YARG Stable o YARG Nightly, segun el canal instalado.
- Reiniciar `cage-kiosk.service`.
- Apagar el kiosko.

`YARG_EXIT_MENU` controla que pasa al cerrar YARG:

- `always`: muestra el menu de mantenimiento.
- `restart`: vuelve a lanzar YARG sin mostrar menu.
- `never`: sale del wrapper.

El perfil fijo se crea en:

```text
/home/kiosk/.config/yarg-kiosk/settings.json
```

Con contenido equivalente a:

```json
{
  "SongFolders": [
    "/home/kiosk/Songs"
  ],
  "ShowAntiPiracyDialog": false,
  "ShowEngineInconsistencyDialog": false,
  "ShowExperimentalWarningDialog": false
}
```

Esto evita depender del selector de archivos para la operacion normal del
kiosko. El boton Browse puede funcionar en builds nightly recientes, pero el
flujo recomendado sigue siendo subir canciones por Samba y escanear desde YARG.

Share Samba:

```text
\\<hostname>\YARG-Songs
```

Con hostname por defecto:

```text
\\minikiosk\YARG-Songs
```

Ruta local:

```text
/home/kiosk/Songs
```

Ruta de compatibilidad dentro de YARG:

```text
/opt/YARG/Songs -> /home/kiosk/Songs
```

Actualizar YARG:

```bash
sudo update-yarg
```

Descargar canciones desde CSV:

```bash
~/download-yarg-songs.sh
```

El instalador crea o copia `~/links.csv` (el `links.csv` de la raiz del repo si
existe). Cada linea puede ser `nombre,url` o solo una URL; antes de descargar,
el script pregunta por cada enlace, y los ZIP pueden extraerse directamente en
la carpeta Songs. Admite enlaces publicos de Google Drive.

## Uso Despues De Instalar Cage/Clone Hero

Despues de reiniciar, systemd inicia:

```text
cage-kiosk.service
```

El servicio ejecuta:

```text
/usr/bin/dbus-run-session -- /usr/local/bin/run-clonehero.sh
```

El wrapper busca Clone Hero en `/opt/CloneHero`, lo lanza fullscreen dentro de
Cage y abre el menu de mantenimiento al salir, salvo que `CLONEHERO_EXIT_MENU`
este en `restart` o `never`.

Share Samba:

```text
\\<hostname>\CloneHero-Songs
```

Con hostname por defecto del camino Clone Hero:

```text
\\miniclonehero\CloneHero-Songs
```

Ruta local:

```text
/home/kiosk/Songs
```

Actualizar Clone Hero:

```bash
sudo update-clonehero
```

Tambien se puede actualizar desde el menu de mantenimiento con la opcion
`Actualizar Clone Hero`.

Descargar canciones desde CSV:

```bash
~/download-clonehero-songs.sh
```

El instalador crea o copia `~/links.csv`. Cada linea puede ser `nombre,url` o
solo una URL. Los ZIP pueden extraerse directamente en la carpeta Songs.

## Uso Despues De Instalar Cage/RPCS3

RPCS3 no se puede configurar de forma desatendida: hay que instalar el
firmware, agregar el juego y mapear los controles una vez. El kiosko lo hace
asi:

1. En el primer arranque `run-rpcs3.sh` no encuentra el juego y **abre la GUI de
   RPCS3**.
2. En la GUI: `File > Install Firmware` y elige
   `/home/kiosk/PS3UPDAT.PUP`; agrega o instala el juego (disco volcado en
   `/home/kiosk/Games`, o PKG/DLC); configura guitarras, bateria, microfono y
   mandos en `Pads`. Para mandos e instrumentos que no son originales de PS3,
   el `Handler` debe ser `evdev` (ya estan `libevdev` y el grupo `input`).
3. Cierra RPCS3. A partir de ahi, el wrapper busca el juego y lo lanza con
   `rpcs3 --no-gui <EBOOT.BIN>`.

Rock Band 3, los DLC y el firmware de PS3 **no se distribuyen con MiniArch**: tu
aportas tu propio volcado del juego. El firmware se descarga desde los
servidores oficiales de PlayStation (`RPCS3_FIRMWARE_URL`).

Como encuentra el juego el wrapper, en orden:

1. `RPCS3_GAME_PATH`, si esta definida y existe.
2. Un archivo `.iso` en `RPCS3_GAMES_DIR` cuyo nombre contiene
   `RPCS3_GAME_MATCH` (por defecto `Rock Band 3`, sin distinguir mayusculas).
3. El primer `PARAM.SFO` cuyo titulo contiene `RPCS3_GAME_MATCH`, en un juego en
   carpeta (estructura `<juego>/PS3_GAME/`) dentro de `RPCS3_GAMES_DIR` o en
   `~/.config/rpcs3/dev_hdd0/disc` (volcados agregados desde la GUI).
4. Solo si no hay disco, un juego instalado en `~/.config/rpcs3/dev_hdd0/game`.
   Un paquete de actualizacion como RB3DX tambien aparece ahi, pero sin los
   datos del juego base no arranca por si solo; RPCS3 lo aplica al lanzar el
   ISO o la carpeta del juego base.

Si no lo encuentra abre la GUI. Desde el menu de mantenimiento (aparece al
salir del juego, salvo `RPCS3_EXIT_MENU=restart` o `never`) la opcion
`Abrir RPCS3` vuelve a abrir la GUI para cambiar controles o agregar juegos.

Rock Band 3 Deluxe desde el menu de mantenimiento:

- `Descargar Rock Band 3 Deluxe (PS3) e instalarlo en RPCS3` ejecuta
  `/usr/local/bin/install-rb3dx` como el usuario del kiosko: descarga `RB3DX_URL`
  (~790 MB, con reanudacion y sin repetir una descarga completa) a
  `~/RB3DX-PS3.zip`, lo valida con `unzip -t`, lo descomprime en `~/RB3DX-PS3/` y
  pregunta si instalar el `.pkg` con `AppRun --headless --installpkg <pkg>`
  (opcion de linea de comandos de RPCS3, que instala y termina sin abrir la GUI).
  RPCS3 aborta (codigo 134) al cerrar en modo headless aunque haya instalado el
  paquete, asi que el script comprueba si aparecio un `PARAM.SFO` nuevo en
  `dev_hdd0/game`. Hace falta tener Rock Band 3 (BLUS30463) ya agregado a RPCS3; si la instalacion
  automatica falla queda el `.pkg` listo para `File > Install Packages/Raps/Edats`.
  Pide al menos 2.5 GB libres. Rock Band 3 Deluxe es un proyecto de fans sin
  licencia publicada; la fuente es la pagina oficial de descargas
  <https://rb3dx.milohax.org/downloads/> (que enlaza el release `nightly` de
  GitHub: no hay version numerada ni URL "latest" estable distinta de esa).
- `Aplicar parche contra el teletransporte de RB3 (solo juego en carpeta)`
  (`install-rb3dx --teleport-fix`) baja `RB3DX_TELEPORT_FIX_URL` (el
  `rb3_ps3_guitar_glitch_fix.7z` de la
  [guia de MiloHax](https://guides.milohax.org/en/rb3/teleport/), ~75 MB) y copia su
  `PS3_GAME` sobre el juego en carpeta, guardando lo reemplazado como `.~N~`.
  La guia describe solo ese procedimiento (`Open Disc Game Folder`, reemplazar
  archivos); como el parche reemplaza archivos dentro de `PS3_GAME`, **no se puede
  aplicar a un `.iso`**: si el juego solo esta como ISO, la opcion avisa y no
  descarga nada. Extrae el ISO a una carpeta para usarlo.

Share Samba para subir juegos:

```text
\\<hostname>\RPCS3-Games
```

Con hostname por defecto: `\\minirpcs3\RPCS3-Games`.

Actualizar RPCS3 (tambien desde el menu de mantenimiento):

```bash
sudo update-rpcs3
```

El updater extrae el AppImage nuevo aparte y solo reemplaza `/opt/RPCS3` si
la extraccion salio bien.
Si ya tienes la ultima version (compara la URL del AppImage con la que guardo la
instalacion en `/opt/RPCS3/.rpcs3-url`), no descarga nada y avisa; `sudo update-rpcs3 --force`
la reinstala igual. Una instalacion anterior sin esa marca descarga una vez.
El enlace `/usr/share/rpcs3` -> `/opt/RPCS3/usr/share/rpcs3` (lo crean el instalador y el updater) deja
que RPCS3 encuentre sus iconos y recursos, que viven dentro del AppImage extraido.

## Uso Despues De Instalar Rock Band 3 Recompilado

El kiosko **no compila ni descarga el juego**. Recibe el ejecutable que compilaste en
otra PC con [ReXGlue](https://github.com/rexglue/rexglue-sdk) y los archivos de tu
propia copia de Rock Band 3 para Xbox 360. En el primer arranque la pantalla muestra
la direccion del kiosko y que falta; al completarse la copia, el juego abre solo.

Copia los archivos a `\\minirb3\RB3-Recomp` (usuario y password del kiosko) o por SSH a
`/home/kiosk/RB3-Recomp`:

| Carpeta | Contenido |
|---|---|
| `nuevo` | `rb3`, sus `.so`, `rb3.toml` y `SHA256SUMS` |
| `disco` | Todo el disco extraido (`gen/main_xbox*`) |
| `tu5` | `default.xex` y `gen/patch_xbox*` del Title Update 5 (Vanilla) |
| `deluxe` | `default.xex` y `gen/patch_xbox*` de Rock Band 3 Deluxe |
| `dlc` | DLC ya instalado (opcional) |

`disco` se copia una sola vez: Vanilla y Deluxe se arman con enlaces duros, sin
duplicar los archivos grandes. Basta con `tu5` o `deluxe` para jugar esa version.

`SHA256SUMS` es obligatorio: con el se comprueba que la copia llego completa antes de
usarla. Se genera en la carpeta donde quedo el ejecutable:

```bash
sha256sum rb3 rb3.toml *.so* > SHA256SUMS
```

`nuevo` admite tambien un `xex.sha256` con lineas `<sha256>  vanilla` y
`<sha256>  deluxe`: los `default.xex` con los que se compilo. Si esta, el kiosko avisa
cuando los archivos del juego no corresponden al ejecutable.

### Actualizar El Juego Recompilado

No hace falta reinstalar: reemplaza el contenido de `nuevo`. Puedes copiar con el juego
abierto, porque el kiosko ejecuta su propia copia. Desde la PC que tiene la compilacion,
con su `SHA256SUMS` ya generado:

```bash
ssh kiosk@minirb3.local 'rm -rf RB3-Recomp/nuevo'
scp -r ./mi-compilacion kiosk@minirb3.local:RB3-Recomp/nuevo
```

Al terminar la copia espera unos 20 segundos, cierra el juego y elige `Volver al juego`
en el menu: ahi se valida y se activa. `rb3-recomp estado` muestra desde cuando esta
activa. Si no se activo, cierra el juego y usa `rb3-recomp activar --forzar` para ver el
motivo.

La version que habia queda guardada y se recupera desde el menu o con
`rb3-recomp revertir`. Las partidas y los registros viven en
`~/.local/share/rb3-recomp`, asi que actualizar no los borra.

Esto actualiza el juego, no los menus ni los scripts de MiniArch (`rb3-recomp`,
`rb3-recomp-ajustes`, `kiosk-menu.sh` y `run-rb3-recomp.sh`). Un kiosko instalado no los
actualiza solo: conserva los de la version de MiniArch con la que se instalo.

### Menu Y Comandos

El menu de mantenimiento permite jugar Vanilla o Deluxe, cambiar la resolucion, el
suavizado, FSR y el idioma del juego, elegir jugadores, perfiles, instrumentos MIDI y microfonos, activar lo
copiado, volver a la version anterior y ver que falta. Por SSH se hace lo mismo con
`rb3-recomp`:

```bash
rb3-recomp estado
rb3-recomp activar --forzar
rb3-recomp revertir
rb3-recomp version vanilla
rb3-recomp resolucion 1440p
rb3-recomp suavizado fxaa
rb3-recomp fsr si
rb3-recomp idioma espanol
rb3-recomp jugadores
rb3-recomp midi
rb3-recomp microfonos
rb3-recomp opciones
```

- `resolucion`: `720p` (la original), `1440p` o `4k`. El juego solo admite multiplos
  enteros de 720p, asi que no hay 1080p exacto; la imagen se ajusta a la pantalla. En
  Windows, con una Radeon RX 6400, dio unos 60 FPS a 720p, 40 a 1440p y 6 a 4K.
- `suavizado`: `ninguno`, `fxaa` o `fxaa-alto`.
- `fsr`: `no` o `si`. FSR 1.0 mejora la imagen al agrandarla a la pantalla (720p en una
  pantalla de 1080p); si el juego ya se dibuja mas grande que la pantalla (1440p o 4k en
  1080p) no hace nada. Requiere un programa compilado con FSR.
- `idioma`: `ingles`, `espanol`, `frances`, `aleman` o `italiano`. Es el idioma de los
  textos del juego, no el del menu del kiosko.
- `jugadores`: el perfil y el tipo de control de cada uno de los cuatro jugadores, y
  crear, renombrar o quitar perfiles. Cada perfil tiene su propia partida en cada
  version. Quitar un perfil no borra sus partidas.
- `midi`: que entrada usan la bateria y el teclado, que nota toca cada pieza o boton (se
  asigna tocando el instrumento o escribiendo el numero), la primera tecla de Pro Keys,
  canal, golpe minimo y una prueba en vivo.
- `microfonos`: hasta cuatro, con su volumen y una prueba de nivel.
- `opciones`: volumen del juego y usar el teclado de la PC como control.

Se aplican a Vanilla y a Deluxe la proxima vez que se abre el juego. Mientras no elijas
nada, decide el `rb3.toml` que llego con el programa. Los perfiles y los ajustes de
estos cuatro menus se guardan en `~/.local/share/rb3-recomp/ajustes.json`.

El DLC se instala desde tu PC, no desde el kiosko. MIDI y microfonos necesitan una
compilacion del juego que los incluya en Linux.

## Uso Despues De Instalar Cage/foot

El camino minimal `install-cage-kiosk.sh` inicia el mismo servicio
`cage-kiosk.service`, pero ejecuta:

```text
/usr/bin/dbus-run-session -- /usr/local/bin/run-cage-foot.sh
```

El wrapper abre `foot` como aplicacion unica dentro de Cage. Es util para un
kiosko base, diagnostico o para instalar tu propia aplicacion despues.

## Configuracion

Variables comunes:

- `DISK_DEVICE`: disco destino. Por defecto `ask`, muestra selector interactivo.
- `ESP_SIZE`, `ROOT_SIZE`, `SWAP_SIZE`: tamanos de las particiones (numero con
  `M` o `G`; por defecto `512M`, `8G` y `2G`). `/home` ocupa el resto del disco.
  Minimos: ESP 256M, root 4G, swap 512M y 2 GiB libres para `/home`; el
  instalador valida el esquema antes de pedir confirmacion.
- `ZRAM_ENABLED`, `ZRAM_MAX_MB`: con `true` (por defecto) se configura zram, un swap
  comprimido en RAM (zstd) con tamano de la mitad de la RAM y tope `ZRAM_MAX_MB`
  (`4096` MiB). Va por delante del swap de disco, que baja a prioridad 10 y queda
  como respaldo si zram se llena, y sube `vm.swappiness` a 100 (con `false` queda en
  10). Aplica a todos los caminos con juego; Cage/foot no usa zram. En equipos
  de 8 a 16 GB evita los tirones de un swap en disco y el OOM del juego.
- `KIOSK_USER`: usuario kiosko.
- `KIOSK_PASSWORD`: password del usuario kiosko.
- `TIMEZONE`: zona horaria.
- `ENABLE_SSH`: habilita OpenSSH si esta en `true`.
- `COPY_LIVE_WIFI`: `true` (por defecto) copia al sistema instalado las redes WiFi
  que `iwd` guardo en el live, como perfiles de NetworkManager, para que el kiosko
  arranque ya conectado (ver "Conectarse a WiFi en el live"). `false` no las copia.
- `ALLOW_INSECURE_DEFAULT_PASSWORD`: permite passwords de ejemplo solo para
  laboratorio.
- `ENABLE_PLYMOUTH`: habilita/deshabilita Plymouth.
- `PLYMOUTH_THEME_NAME`: nombre del tema Plymouth.
- `PLYMOUTH_IMAGE_PATH`: imagen PNG opcional para Plymouth. En Cage/YARG y
  Cage/Clone Hero, si se deja el valor por defecto, el instalador elige primero
  un asset por camino y resolucion.
- `PLYMOUTH_TARGET_RESOLUTION`: resolucion final usada para preparar la imagen
  de Plymouth. En Cage/YARG y Cage/Clone Hero se calcula desde la resolucion
  elegida.
- `CURSOR_PATH`: cursor personalizado (por defecto `./assets/cursor/`, que trae
  `guitar-pick-left.png`). Los caminos con juego lo instalan como
  tema `MiniArchPick` (con `xcursorgen`); el camino foot no lo usa.
- `CURSOR_HIDE_SECONDS`: segundos sin mover el cursor antes de ocultarlo en los
  juegos (`3` por defecto, `0` no lo oculta); reaparece al moverlo. Usa `unclutter`,
  que solo actua sobre ventanas X11 (XWayland): no tiene efecto con
  `YARG_FORCE_WAYLAND=true` ni `RB3_RECOMP_VIDEO_DRIVER=wayland`. En RPCS3 se activa
  ademas su ajuste propio, que sirve en ambos casos. En los menus (`foot`) el cursor
  se oculta al teclear, con cualquier valor.
- `LOG_FILE`: archivo donde se guarda la salida detallada de la instalacion.
- `VERBOSE_INSTALL`: si es `true`, muestra en consola la salida completa de
  `pacman`, `pacstrap`, `unzip`, `grub-mkconfig`, etc. Por defecto es `false`.

Variables de Cage/YARG:

- `ROOT_PASSWORD`: password de root. Cage lo exige con valor real.
- `KIOSK_HOSTNAME`: hostname. Por defecto `minikiosk` (YARG y foot),
  `miniclonehero` (Clone Hero), `minirpcs3` (RPCS3) o `minirb3` (RB3 recompilado).
- Las variables de si/no aceptan `true`/`false` y tambien `yes`/`no`, `si`/`no` y
  `1`/`0`, sin distinguir mayusculas. Otro valor detiene el instalador con un mensaje.
- `INSTALL_NVIDIA`: `true`, `false` o vacio para preguntar. Instala `nvidia-open`
  y `nvidia-utils`, que **solo soportan GPU Turing o mas nuevas** (GTX 16xx,
  RTX 20xx en adelante). Ver "NVIDIA y tarjetas anteriores a Turing".
- `NVIDIA_SKIP_GPU_CHECK`: `true` omite la deteccion de GPU (ver mas abajo).
- `SAMBA_GUEST`: `true` (por defecto) permite acceso sin password a los shares;
  `false` exige el usuario Samba del kiosko (password elegida en la
  instalacion). En Rock Band 3 recompilado el valor por defecto es `false`, porque
  lo que se copia al share se ejecuta en el kiosko.
- `SAMBA_HOSTS_ALLOW`: redes o hosts permitidos en Samba, por ejemplo
  `"192.168.0.0/16 127."`. Vacio no restringe. Aplica a todos los shares y solo
  se escribe en un `smb.conf` nuevo. Samba exige siempre SMB2 o superior.
- `GITHUB_TOKEN`: token opcional para las consultas a `api.github.com` de los
  canales `stable-latest`, `nightly` y `latest` (evita el limite de 60
  peticiones/hora por IP). Si GitHub responde 403/429 el instalador y los
  updaters lo indican; en un updater usa
  `sudo --preserve-env=GITHUB_TOKEN update-yarg`. No se guarda en el sistema.
- `YARG_RELEASE_CHANNEL`: `stable`, `stable-latest`, `nightly` o `ask`.
- `YARG_URL`: ZIP estable de YARG.
- `YARG_SHA256`: sha256 opcional de `YARG_URL`. En `stable-latest` y `nightly`
  se verifica el digest que publica la API de GitHub cuando existe. Si el hash
  no coincide, la instalacion y `update-yarg` abortan.
- `YARG_STABLE_API_URL`: endpoint del ultimo release estable.
- `YARG_STABLE_ASSET_REGEX`: patron usado para elegir el ZIP Linux estable.
- `YARG_NIGHTLY_API_URL`: endpoint del ultimo nightly.
- `YARG_NIGHTLY_ASSET_REGEX`: patron para elegir el ZIP Linux del nightly.
- `YARG_SONGS_DIR`: carpeta local de canciones. Por defecto
  `/home/${KIOSK_USER}/Songs`; `/opt/YARG/Songs` se crea como enlace hacia
  esta ruta para compatibilidad.
- `YARG_PERSISTENT_DATA_DIR`: perfil persistente de YARG.
- `YARG_RESOLUTION`: `4k`, `2k`, `1080p`, `720p` o `ask`.
- `YARG_FORCE_SOFTWARE_RENDER`: `true` fuerza llvmpipe/software render;
  `false` permite usar la GPU disponible, recomendado para GPU passthrough.
- `YARG_FORCE_WAYLAND`: experimental. `true` lanza YARG con `-force-wayland`
  (Wayland nativo dentro de Cage); `false`, el valor por defecto, usa XWayland,
  que es el camino mas compatible. Sin probar en hardware real.
- `YARG_EXIT_MENU`: `always` muestra menu al salir de YARG; `restart`
  relanza YARG directo; `never` sale del wrapper.
- `YARG_AUDIO_OUTPUT` / `YARG_AUDIO_VOLUME`: salida de audio preferida (`hdmi` por
  defecto, `analog` o `auto`) y volumen al arrancar (`0` a `1`, `1.0` por defecto).
  Funcionan igual que `RPCS3_AUDIO_OUTPUT` / `RPCS3_AUDIO_VOLUME`.
- `YARG_PIPEWIRE_QUANTUM`: ciclo de PipeWire en muestras (`128` por defecto; vacio no
  lo toca). Igual que `RPCS3_PIPEWIRE_QUANTUM`.
- `YARG_EXIT_HOTKEY`: `true` (por defecto) instala el atajo **Ctrl+Alt+Q** para cerrar
  YARG desde el teclado; el wrapper vuelve entonces al menu de mantenimiento.
  Comparte script con RPCS3 y Clone Hero (`/usr/local/bin/kiosk-exit-hotkey.py`).
- `YARG_MIN_DISK_GB`: disco minimo en GB. Por defecto `32`.

Variables de Cage/Clone Hero:

- `CLONEHERO_RELEASE_CHANNEL`: `latest`, `url` o `ask`.
- `CLONEHERO_URL`: descarga fija de Clone Hero cuando se usa `url`.
- `CLONEHERO_SHA256`: sha256 opcional de `CLONEHERO_URL`. En el canal `latest`
  se verifica el digest que publica la API de GitHub cuando existe.
- `CLONEHERO_API_URL`: endpoint del ultimo release.
- `CLONEHERO_ASSET_REGEX`: patron usado para elegir el asset Linux.
- `CLONEHERO_SONGS_DIR`: carpeta local de canciones. Por defecto
  `/home/${KIOSK_USER}/Songs`; el perfil de Clone Hero enlaza su carpeta
  `Songs` hacia esta ruta.
- `CLONEHERO_DATA_DIR`: perfil persistente de Clone Hero.
- `CLONEHERO_RESOLUTION`: `4k`, `2k`, `1080p`, `720p` o `ask`.
- `CLONEHERO_FORCE_SOFTWARE_RENDER`: `true` fuerza llvmpipe/software render.
- `CLONEHERO_EXIT_MENU`: `always` muestra menu al salir de Clone Hero;
  `restart` relanza Clone Hero directo; `never` sale del wrapper.
- `CLONEHERO_AUDIO_OUTPUT` / `CLONEHERO_AUDIO_VOLUME`: salida de audio preferida
  (`hdmi` por defecto, `analog` o `auto`) y volumen al arrancar (`0` a `1`, `1.0`
  por defecto). Funcionan igual que `RPCS3_AUDIO_OUTPUT` / `RPCS3_AUDIO_VOLUME`.
- `CLONEHERO_PIPEWIRE_QUANTUM`: ciclo de PipeWire en muestras (`128` por defecto; vacio
  no lo toca). Igual que `RPCS3_PIPEWIRE_QUANTUM`.
- `CLONEHERO_EXIT_HOTKEY`: `true` (por defecto) instala el atajo **Ctrl+Alt+Q** para
  cerrar Clone Hero desde el teclado (mismo script que YARG y RPCS3).
- `CLONEHERO_MIN_DISK_GB`: disco minimo en GB. Por defecto `32`.

Variables de Cage/RPCS3:

- `RPCS3_URL`: descarga fija del AppImage. Si esta vacia se usa el ultimo
  release de `RPCS3/rpcs3-binaries-linux`.
- `RPCS3_API_URL` / `RPCS3_ASSET_REGEX`: endpoint del ultimo release y patron
  del AppImage de Linux x86_64.
- `RPCS3_DOWNLOAD_FIRMWARE`: `true` (por defecto) descarga el firmware en el
  home del usuario; `false` lo omite.
- `RPCS3_FIRMWARE_URL`: URL del `PS3UPDAT.PUP`.
- `RB3DX_DOWNLOAD`: `true` (por defecto) descarga la ultima build de Rock Band 3
  Deluxe para PS3 (~750 MB) a `/home/<usuario>/RB3DX-PS3.zip`; `false` la omite.
- `RB3DX_URL`: URL del zip de RB3DX (por defecto la build `develop` en nightly.link).
  La opcion del menu de mantenimiento usa esta misma URL.
- `RB3DX_TELEPORT_FIX_URL`: URL del `rb3_ps3_guitar_glitch_fix.7z` que baja la opcion
  del parche contra el teletransporte (solo juego en carpeta, no `.iso`).
- `RB3DX_DOWNLOAD_CONFIGS`: `true` (por defecto) descarga los tres perfiles de
  configuracion de la guia de MiloHax (`recommended`, `minimum`, `potato`) como
  `/home/<usuario>/RB3DX-config-<perfil>.zip`. El instalador reescribe cada zip
  para Linux: las rutas quedan relativas a `~/.config/rpcs3`
  (`custom_configs/config_BLUS30463.yml` y `dev_hdd0/.../dx_high_memory.dta`), se
  corrige `Shader Mode` (valor que RPCS3 ya no acepta), el renderer de audio
  `XAudio2` (solo Windows) pasa a `Cubeb`, el buffer de audio baja a
  `RPCS3_AUDIO_BUFFER_MS` y el perfil usa las fuentes de microfono por jugador.
  Todos traen `Debug Console Mode`, que RB3DX necesita para arrancar.
- `RB3DX_CONFIG_PROFILE`: perfil que se **aplica** durante la instalacion:
  `recommended` (equipo que cumple los requisitos recomendados), `minimum`
  (menos resolucion, sin VSync y menos precision; es el que mejor va en un equipo
  justo como un Ryzen de 35 W con graficos integrados), `potato` (experimental,
  OpenGL) o `none`. Vacio = el instalador pregunta (por defecto `recommended`). Se
  descomprime en `~/.config/rpcs3`; los otros dos quedan como zips y se cambia de
  perfil con `unzip -o ~/RB3DX-config-minimum.zip -d ~/.config/rpcs3`.
- `RB3DX_RESOLUTION_SCALE`: escala de resolucion de RPCS3 en %, aplicada al perfil
  elegido (`100` = nativa, el valor que conviene con graficos integrados; el perfil
  `recommended` trae `150`). `perfil` deja el valor que trae cada perfil. Vacio = el
  instalador pregunta (por defecto `100`). Rango valido: 25 a 400.
- `RB3DX_CONFIG_BASE_URL`: carpeta donde estan los zips de los perfiles.
- `RPCS3_GAMES_DIR`: carpeta de juegos y share Samba. Por defecto
  `/home/${KIOSK_USER}/Games`.
- `RPCS3_GAME_PATH`: ruta fija al `.iso` o al `EBOOT.BIN` a lanzar; tiene
  prioridad sobre la deteccion automatica.
- `RPCS3_GAME_MATCH`: texto que debe contener el nombre del `.iso` o el titulo
  del juego en su `PARAM.SFO`. Por defecto `Rock Band 3`.
- `RPCS3_AUDIO_OUTPUT`: salida de audio preferida: `hdmi` (HDMI/DP, por defecto),
  `analog` o `auto`. Crea una regla de WirePlumber en
  `~/.config/wireplumber/wireplumber.conf.d/` que sube la prioridad de esos sinks;
  si el dispositivo preferido no existe se usa el otro. Para cambiarlo despues,
  edita o borra `51-kiosk-audio-output.conf` y reinicia `cage-kiosk.service`.
- `RPCS3_AUDIO_VOLUME`: volumen de la salida de audio al arrancar, de `0` a `1`
  (`1.0` = 100 %, por defecto). Se fija con `wpctl` en cada arranque del wrapper y
  quita el silencio; vacio no lo toca. Util porque WirePlumber puede dejar un
  sink HDMI en 40 %.
- `RPCS3_EXIT_HOTKEY`: `true` (por defecto) instala `/usr/local/bin/kiosk-exit-hotkey.py`,
  que el wrapper arranca para cerrar RPCS3 con **Ctrl+Alt+Q** en el teclado; el
  wrapper vuelve entonces al menu de mantenimiento. Cage no procesa Alt+F4 y
  RPCS3 sin GUI no tiene atajo de teclado para cerrarse. Con un control no hace
  falta: su boton **Guide** abre el menu de RPCS3, que trae la opcion de salir
  del juego. Ignora guitarras y baterias. `false` no lo instala.
  Manda SIGTERM y, si el proceso sigue vivo a los 3 segundos, SIGKILL: la GUI de
  RPCS3 atrapa SIGTERM y no se cierra con ella. En la **GUI** (opcion 6 del menu) es
  mejor cerrar con su propio atajo, **Ctrl+Q**, que cierra con calma y guarda la
  configuracion; `Ctrl+Alt+Q` la mata de golpe y pierde lo que no hayas guardado, asi
  que usalo como salida de emergencia (por ejemplo, si la GUI se cuelga). El atajo
  esta pensado para el juego lanzado con `--no-gui`, que no tiene otra forma de
  cerrarse desde el teclado.
- `RPCS3_PIPEWIRE_QUANTUM`: tamano de ciclo de PipeWire en muestras a 48 kHz (por
  defecto `128` = 2.7 ms; el de PipeWire es `1024` = 21 ms). El wrapper lo aplica en
  cada arranque con `pw-metadata -n settings 0 clock.force-quantum`. Cada etapa de
  un microfono USB (dispositivo, fuente mono, lectura de RPCS3) puede sumar un
  ciclo, asi que bajarlo reduce la latencia de los microfonos y del audio. No es el
  USB lo que limita: un microfono USB anade solo unos pocos ms. Cuesta algo de CPU y
  puede provocar chasquidos cuando el juego da caidas de FPS; si pasa, sube a `256`.
  Medido en un Ryzen 5 3400GE de 35 W: 128 sin errores de audio. Vacio no lo toca.
- `RPCS3_PERF_OVERLAY`: `true` activa el overlay de rendimiento de RPCS3 (FPS y
  grafica de frametime) en los perfiles RB3DX descargados; los perfiles de
  MiloHax lo traen apagado. Util para validar el rendimiento de una instalacion
  nueva; en uso normal conviene `false`. Vacio = el instalador pregunta (por
  defecto no). Para cambiarlo despues, en
  `~/.config/rpcs3/custom_configs/config_BLUS30463.yml`, seccion `Video >
  Performance Overlay`: `Enabled`, `Enable Framerate Graph` y `Enable Frametime
  Graph`.
- `RPCS3_AUDIO_BUFFER_MS`: buffer de audio de RPCS3 (`Desired Audio Buffer
  Duration`, en ms) que llevan los perfiles RB3DX descargados. Por defecto `32`,
  el de `recommended`; `minimum` y `potato` traen `100`, que suma latencia en un
  juego de ritmo. Un valor mas bajo puede provocar chasquidos cuando el juego da
  una caida de FPS; si pasa, sube a 48 o 64. Vacio deja el valor de cada perfil.
- `RPCS3_MIC_SINGLE_MATCH` y `RPCS3_MIC_SPLIT_MATCH`: expresiones regulares sobre
  el nombre de una fuente de audio USB (por defecto `Logitech` y `USBMIC|SingStar`).
  Rock Band 3 admite hasta 3 cantantes y RPCS3 abre un dispositivo por jugador,
  asi que el wrapper expone tres fuentes mono, `Mic_P1`, `Mic_P2` y `Mic_P3`, en
  este orden: primero cada microfono individual (`SINGLE_MATCH`, el Logitech
  oficial de Rock Band), luego cada adaptador estereo de dos microfonos
  (`SPLIT_MATCH`, el SingStar USBMIC: canal izquierdo = azul, derecho = rojo). Con
  un Logitech y un SingStar quedan Logitech = P1, azul = P2 y rojo = P3. Se
  ejecuta antes de cada arranque del juego, asi que toma dispositivos conectados
  despues, y solo recrea las fuentes si cambiaron. No hace falta que esten
  conectados al instalar. Con esta opcion los perfiles RB3DX descargados llevan
  `Microphone Type: Standard` y esos tres nombres. Ambas vacias la desactivan. El
  tipo `Real SingStar` no funciona con Rock Band 3 (el juego pide "connect a mic").
- `RPCS3_MIC_SINGLE_VOLUME` y `RPCS3_MIC_VOLUME`: volumen de captura de cada tipo
  (por defecto `75%` y `35%`). Salen al maximo de fabrica (+15 dB el Logitech,
  +24 dB el SingStar) y cada microfono mueve la flecha de otro jugador; 75 % son
  +7 dB en el Logitech y 35 % son -4 dB en el SingStar. Vacio no lo toca.
- `RPCS3_MIDI_DRUMS`: `true` (por defecto) detecta, antes de cada arranque del
  juego, el primer dispositivo MIDI de una tarjeta de sonido (un e-kit por USB) y
  lo escribe como `Drums` en `Emulated Midi devices` de la configuracion de Rock
  Band 3. RPCS3 guarda el nombre del puerto ALSA con su numero de cliente (por
  ejemplo `Alesis Nitro:Alesis Nitro MIDI 1 32:0`), que cambia segun el orden en
  que se enumera el USB; por eso se actualiza solo. Sin dispositivo MIDI no toca
  nada. El kit debe estar en el canal MIDI 10 con el mapeo GM estandar. Para
  navegar por los menus hace falta ademas un control (el e-kit no navega).
- `RPCS3_MIDI_NOTE_OVERRIDE`: notas que el kit manda distintas a lo esperado,
  `"NOTA=Pieza,NOTA=Pieza"`; se escribe en `Midi id to note override` de
  `~/.config/rpcs3/rb3drums.yml`. Ejemplo: `49=Ride,51=Crash` si crash y ride
  llegan invertidos (el Alesis Nitro). Piezas validas: `Kick`, `HihatPedal`,
  `Snare`, `SnareRim`, `HiTom`, `LowTom`, `FloorTom`, `HihatWithPedalUp`, `Hihat`,
  `Ride`, `Crash`. Vacio no toca el archivo. Si no esta definida, el instalador la
  **pregunta** en el modo asistido (con un `.env` cargado no pregunta) y valida el
  formato `NOTA=Pieza` separado por comas.
- `RPCS3_PAD_CONFIG` y `RPCS3_PAD_DEVICE`: `true` (por defecto) instala
  `~/.config/rpcs3/input_configs/global/Default.yml` con el jugador 1 en el handler
  **SDL** y el control `RPCS3_PAD_DEVICE` (por defecto `Xbox Series X Controller 1`,
  el nombre que SDL da a un control Xbox Series con su numero). Sin ese archivo
  RPCS3 asigna el teclado al jugador 1 y un control no navega por los menus, lo
  que con un e-kit (que no navega) deja el juego inutilizable. La plantilla es
  `assets/rpcs3-input-Default.yml`, tal como la guarda RPCS3 desde Pad Settings,
  y se presenta al juego como un control de PS3 (VID/PID de DualShock 3). Si usas
  otro control, pon su nombre en `RPCS3_PAD_DEVICE` (lo ves en la GUI, en
  `Pads > Device`) o configúralo en la GUI. No se pisa una configuracion
  existente. Con el control mapeado ya no hay teclado como jugador 1.
- `RPCS3_PAD_AUTO`: `true` (por defecto) instala `/usr/local/bin/rpcs3-pads.py`, que
  el wrapper ejecuta **antes de cada arranque del juego**. Le pregunta a SDL (la
  biblioteca que trae RPCS3) que controles hay conectados y en que orden se
  detectaron, y reescribe solo el handler y el dispositivo de los jugadores 1 y 2 en
  `input_configs/global/Default.yml`: con un control, ese es el jugador 1; con dos,
  el primero detectado es el 1 y el segundo el 2, con el mismo mapeo de botones. Sin
  controles no toca nada. Asi no hace falta saber el nombre SDL de cada modelo ni
  elegirlo en la GUI. Las guitarras y baterias, que SDL tambien lista como controles,
  se ignoran por nombre (Santroller, Guitar, Drum, Rock Band, Harmonix...); la
  variable de entorno `RPCS3_PAD_EXCLUDE` (expresion regular) sustituye esa lista.
  Limites: un control conectado **despues** de arrancar no se
  asigna hasta reiniciar el juego, y el orden "primero/segundo" sigue el de deteccion
  de SDL, que tras un arranque con los dos ya conectados depende de como los enumere
  el kernel. Si un control esta en modo X-input (p. ej. un 8BitDo, `Start+X` segun el
  modelo) SDL lo nombra "Xbox 360 Controller". Se puede probar sin escribir nada con
  `python3 /usr/local/bin/rpcs3-pads.py --dry-run`. `false` deja la configuracion
  fija.
- `RPCS3_QT_PLATFORM`: vacio (automatico), `wayland` o `xcb` (XWayland). Util
  si la ventana no aparece o falla el teclado/mando.
- `RPCS3_EXIT_MENU`: `always` muestra el menu al salir del juego; `restart`
  relanza directo; `never` sale del wrapper.
- `RPCS3_MIN_DISK_GB`: disco minimo en GB. Por defecto `32`.

Variables de Rock Band 3 recompilado:

- `RB3_RECOMP_DIR`: carpeta compartida (share `RB3-Recomp`). Por defecto
  `/home/<usuario>/RB3-Recomp`; debe estar dentro de `/home`, por los enlaces duros.
- `RB3_RECOMP_VERSION`: version que abre la primera vez, `deluxe` (por defecto) o
  `vanilla`. Despues se recuerda la ultima elegida en el menu.
- `RB3_RECOMP_EXIT_MENU`: `always`, `restart` o `never`, igual que `RPCS3_EXIT_MENU`.
- `RB3_RECOMP_EXIT_HOTKEY`: `true` (por defecto) permite cerrar el juego con
  **Ctrl+Alt+Q**.
- `RB3_RECOMP_VIDEO_DRIVER`: vacio (lo elige SDL), `wayland` o `x11`.
- `RB3_RECOMP_AUDIO_OUTPUT`, `RB3_RECOMP_AUDIO_VOLUME` y
  `RB3_RECOMP_PIPEWIRE_QUANTUM`: igual que las de RPCS3.
- `RB3_RECOMP_AUDIO_FRAMES`: bufer de audio del juego en muestras (`256` por defecto,
  unos 5 ms). El juego usa SDL y, sin esta variable, abre la salida con 1024 muestras
  (21 ms) aunque PipeWire trabaje a 128. Vacio deja el valor de SDL; si hay chasquidos,
  sube a `512`. Al cambiarlo hay que volver a calibrar el retardo dentro del juego.
- `RB3_RECOMP_MIN_DISK_GB`: disco minimo en GB. Por defecto `32`.

Nota: `REQUIRE_ROOT_PASSWORD` existe como control interno. Los caminos Cage lo
activan por defecto.

## Estructura Del Proyecto

```text
MiniArch/
|-- install-cage-kiosk.sh      # Orquestador Cage/foot minimal
|-- install-cage-clonehero.sh  # Orquestador Cage/Clone Hero integrado
|-- install-cage-rb3-recomp.sh # Orquestador Cage/Rock Band 3 recompilado
|-- install-cage-rpcs3.sh      # Orquestador Cage/RPCS3 (Rock Band 3)
|-- install-cage-yarg.sh       # Orquestador Cage/YARG integrado
|-- scripts/
|   |-- clone-miniarch.sh       # Clona disco, cambia UUIDs y puede expandir /home
|   |-- expand-home.sh          # Expande /home despues de clonar
|   `-- check-encoding.sh       # CI: sin BOM, mojibake ni CRLF
|-- lib/
|   |-- common.sh              # Logging, prompts y limpieza compartidos
|   |-- validation.sh          # Validacion de entorno, seguridad, red y disco
|   |-- partitioning.sh        # GPT/UEFI, formateo, montaje y swap
|   |-- base_install.sh        # Pacstrap base y fstab
|   |-- bootloader.sh          # GRUB UEFI y arranque silencioso
|   |-- plymouth.sh            # Plymouth compartido
|   |-- drivers.sh             # Drivers, PipeWire, codecs y Bluetooth
|   |-- cage.sh                # Cage, usuario y wrapper de YARG
|   |-- kiosk_runtime.sh       # Prologo, menu y servicio comunes de los kioscos
|   |-- clonehero.sh           # Clone Hero, Samba, updater y CSV
|   |-- rb3_recomp.sh          # RB3 recompilado: share, rb3-recomp, menu y wrapper
|   |-- rb3_recomp_ajustes.py  # RB3 recompilado: perfiles, MIDI, microfonos y volumen
|   |-- rpcs3.sh               # RPCS3, firmware, Samba, wrapper y updater
|   |-- yarg.sh                # YARG, settings, Samba, rendimiento y updater
|   |-- customization.sh       # Mensajes, cursor, assets y scripts extra
|   `-- finalization.sh        # Red, SSH opcional, limpieza y desmontaje
|-- assets/
|   |-- README.md
|   |-- yarg_720p.png            # Plymouth del camino YARG
|   |-- yarg_1080p.png
|   |-- clonehero_720p.png       # Plymouth del camino Clone Hero
|   |-- clonehero_1080p.png
|   |-- plymouth-image_720p.png  # imagen generica de respaldo
|   |-- plymouth-image_1080p.png
|   |-- rpcs3_720p.png           # Plymouth del camino RPCS3
|   |-- rpcs3_1080p.png
|   |-- rpcs3-input-Default.yml  # entrada de RPCS3: jugador 1 = control Xbox
|   |-- create-example-assets.sh # genera una imagen de ejemplo con ImageMagick
|   |-- plymouth-image.png.example
|   `-- cursor/                  # guitar-pick-left.png (ver cursor/README.md)
|-- docs/
|   `-- historico/instalador-openbox/   # Specs del instalador OpenBox (obsoletos, archivados)
|-- tests/
|   |-- test_assets.bats
|   |-- test_common.bats
|   |-- test_env_loader.bats
|   |-- test_nvidia.bats
|   |-- test_partition_sizes.bats
|   |-- test_song_paths_and_menu.bats
|   |-- test_kiosk_runtime.bats
|   |-- test_kiosk_installer.bats
|   |-- test_validation.bats
|   |-- test_partitioning.bats
|   |-- test_base_install.bats
|   |-- test_bootloader.bats
|   |-- test_plymouth.bats
|   |-- test_rpcs3.bats
|   |-- test_rb3_recomp.bats
|   |-- test_rb3_recomp_ajustes.bats
|   |-- test_repo_hygiene.bats
|   |-- test_drivers.bats
|   |-- test_disk_safety.bats
|   |-- test_disk_scripts.bats
|   |-- test_updaters.bats
|   |-- test_wrappers.bats
|   |-- test_docs.bats
|   |-- test_cursor_hide.bats   # Ocultar el cursor quieto
|   |-- test_customization.bats
|   |-- test_finalization.bats
|   `-- test_integration.bats
```

La suite BATS cubre los modulos compartidos (`validation`, `partitioning`,
`bootloader`, `plymouth`, `drivers`, `finalization`, `customization`, `common`),
el cargador del `.env`, la proteccion del disco, la deteccion de NVIDIA, los
tamanos de particion, el camino RPCS3 (con `find_game` y `update-rpcs3`
ejecutados de verdad) y el de Rock Band 3 recompilado (`rb3-recomp`, su menu y su
wrapper). Los wrappers de YARG y Clone Hero se generan y se ejecutan con programas
simulados (`test_wrappers.bats`); las pruebas de integracion estan omitidas
(ver #12 y #24). `scripts/clone-miniarch.sh` y `scripts/expand-home.sh` se prueban
con herramientas de disco simuladas (`test_disk_scripts.bats`): si los cambias,
pruebalos tambien en una VM con un disco de prueba.

## Desarrollo Y Pruebas

Instala BATS en Linux/WSL:

```bash
sudo apt-get update
sudo apt-get install bats
```

Ejecuta pruebas:

```bash
bats tests/*.bats
```

Valida sintaxis:

```bash
bash -n install-cage-kiosk.sh
bash -n install-cage-yarg.sh
bash -n install-cage-clonehero.sh
bash -n install-cage-rpcs3.sh
bash -n install-cage-rb3-recomp.sh
bash -n scripts/clone-miniarch.sh scripts/expand-home.sh
for file in lib/*.sh; do bash -n "$file"; done
```

## Troubleshooting

### No se detecta Arch Linux

Ejecuta los instaladores desde el live ISO de Arch Linux. Deben existir
`/etc/arch-release` y `pacstrap`.

### No hay red

Si usas WiFi, conectate primero con `iwctl` (ver "Conectarse a WiFi en el live").

```bash
ip link
ping -c 3 archlinux.org
```

Levanta la interfaz si hace falta:

```bash
ip link set <interfaz> up
dhcpcd
```

### El disco no existe

```bash
lsblk
```

Configura `DISK_DEVICE` en `.env`, por ejemplo:

```bash
DISK_DEVICE=/dev/vda
```

### NVIDIA y tarjetas anteriores a Turing

`nvidia-open` solo soporta Turing (GTX 16xx / RTX 20xx) y posteriores. Con el
driver 590, Arch dejo fuera Pascal (GTX 10xx) y anteriores; para esas tarjetas
solo existe `nvidia-580xx-dkms` en el AUR, que hay que compilar a mano.

Los instaladores detectan la GPU con `lspci` (el nombre del chip indica la
generacion: `GP`/`GM`/`GK`/`GV`... son anteriores a Turing; `TU`/`GA`/`AD`/`GB`
son compatibles):

- Si pides el driver (`INSTALL_NVIDIA=true` o respondes `s`) y la GPU es anterior
  a Turing, **no se instala** `nvidia-open` y se usa Mesa/nouveau, porque
  `nvidia-utils` pone nouveau en la lista negra y el equipo se quedaria sin
  video. El instalador lo avisa.
- Al preguntar, muestra la GPU detectada y si es compatible.
- `NVIDIA_SKIP_GPU_CHECK=true` omite la proteccion (falsos positivos, GPU en
  passthrough...).
- Si no se detecta GPU NVIDIA, solo avisa y respeta tu eleccion.

Para una GTX 10xx, instala `nvidia-580xx-dkms` desde el AUR despues de la
instalacion (con `base-devel`, `git` y los headers del kernel).

### Plymouth falla

Plymouth es opcional en el camino Cage. Si el paquete, tema o asset falla, el
instalador debe continuar sin pantalla personalizada.

Si ImageMagick no esta disponible, el instalador intenta copiar el PNG sin
redimensionarlo en vez de fallar por el escalado.

La imagen se mantiene hasta que Cage dibuja gracias a dos ajustes en
`/etc/systemd/system`: `cage-kiosk.service.d/20-plymouth.conf` y
`plymouth-quit.service.d/kiosko.conf`. Si dan problemas en tu equipo, borralos,
ejecuta `sudo systemctl daemon-reload` y reinicia.

### Cage no arranca YARG

```bash
systemctl status cage-kiosk.service
journalctl -u cage-kiosk.service -b
ls -la /opt/YARG
```

Si el binario no existe, el wrapper abre `foot`. Puedes reinstalar con:

```bash
sudo update-yarg
```

### Clone Hero no arranca

```bash
systemctl status cage-kiosk.service
journalctl -u cage-kiosk.service -b
ls -la /opt/CloneHero
```

Si el binario no existe, el wrapper abre el menu de mantenimiento. Reinstala con:

```bash
sudo update-clonehero
```

Si el menu de mantenimiento no puede actualizar, revisa que
`CLONEHERO_URL` (canal `url`) o el release de `clonehero-game/releases` (canal
`latest`) tengan un asset Linux.

### RPCS3 no arranca el juego

```bash
systemctl status cage-kiosk.service
journalctl -u cage-kiosk.service -b | grep -i rpcs3
ls -la /opt/RPCS3 /home/kiosk/Games
```

- Si ves `no se encontro el juego`, el titulo no coincide: revisa
  `RPCS3_GAME_MATCH` o fija `RPCS3_GAME_PATH` al `.iso` o al `EBOOT.BIN`.
- Si la ventana no aparece o no responde el teclado/mando, prueba
  `RPCS3_QT_PLATFORM="xcb"` (XWayland) o `"wayland"`. En un kiosko ya instalado se
  cambia en `/usr/local/bin/run-rpcs3.sh`, no en `.env`, y se aplica con
  `sudo systemctl restart cage-kiosk.service`.
- RPCS3 necesita Vulkan y una CPU con AVX2; en maquinas virtuales sin GPU no
  correra a una velocidad jugable.
- Si un juego dejo de funcionar de repente, borra la cache (es seguro; solo
  guarda logs y shaders compilados, y el siguiente arranque tarda mas):
  `rm -rf ~/.cache/rpcs3`.
- Si los objetos aparecen de golpe mientras se compilan shaders, en
  `Config > GPU` pon `Shader Mode` en `Async with Shader Interpreter`.
- Si RPCS3 reporta `Failed to set RLIMIT_MEMLOCK size to 2 GiB`, revisa que
  `cage-kiosk.service` tenga `LimitMEMLOCK=infinity` (el instalador lo agrega).

### Rock Band 3 recompilado no abre

```bash
rb3-recomp estado
journalctl -u cage-kiosk.service -b | grep -i rb3
ls -la ~/.local/share/rb3-recomp/logs
```

- `los archivos no coinciden con SHA256SUMS`: la copia de `nuevo` quedo incompleta;
  vuelve a copiarla.
- `faltan bibliotecas del sistema`: el ejecutable usa una biblioteca que el kiosko no
  tiene; el mensaje dice cual.
- `Bus error` al abrir: `/dev/shm` no tiene espacio para la memoria de la consola
  emulada. Revisa `df -h /dev/shm`.
- Si la ventana no aparece, prueba `RB3_RECOMP_VIDEO_DRIVER="x11"` o `"wayland"`. En un
  kiosko ya instalado se cambia en `/usr/local/bin/run-rb3-recomp.sh`, no en `.env`, y se
  aplica con `sudo systemctl restart cage-kiosk.service`.
- Si `rb3-recomp midi` no muestra el instrumento, revisa que aparezca en `aseqdump -l` y
  que exista `/dev/snd/seq` (`sudo modprobe snd-seq`).

### Necesito ver la salida completa del instalador

Por defecto, MiniArch oculta la salida ruidosa de `pacman`, `pacstrap`,
`mkfs`, `grub-mkconfig`, `mkinitcpio`, `curl` y `unzip`, pero la conserva en
`LOG_FILE`.

Para modo detallado:

```bash
VERBOSE_INSTALL=true ./install-cage-yarg.sh
```

O define en `.env`:

```bash
VERBOSE_INSTALL=true
```



### Audio no funciona

Revisa hardware ALSA:

```bash
aplay -l
aplay -L | grep -i pipewire
```

Revisa PipeWire/Pulse:

```bash
pactl info
pactl list short sinks
journalctl -u cage-kiosk.service -b | grep -Ei 'pipewire|wireplumber|dbus|alsa|bass'
```

Si `pactl info` falla, revisa que el wrapper este arrancando con DBus de sesion
y que no haya procesos PipeWire stale del usuario.

### Samba no aparece

```bash
sudo systemctl status smb nmb
testparm
grep -A10 "\[YARG-Songs\]" /etc/samba/smb.conf   # o [CloneHero-Songs] / [RPCS3-Games]
ls -la /home/kiosk/Songs                         # RPCS3: /home/kiosk/Games
```

### Instrumentos no funcionan

```bash
ls -l /etc/udev/rules.d/69-hid.rules
```

Reconecta el dispositivo despues de instalar para que udev aplique la regla.

## Seguridad

- No versiones `.env`.
- Cambia `KIOSK_PASSWORD` y `ROOT_PASSWORD`.
- El usuario kiosko tiene sudo sin password para mantenimiento.
- Samba permite guest en `YARG-Songs`, `CloneHero-Songs` y `RPCS3-Games`; no los
  expongas a redes no confiables. `RB3-Recomp` pide password.
- `ENABLE_SSH=false` es el valor recomendado para Cage. Rock Band 3 recompilado lo
  habilita por defecto para copiar el juego; ponlo en `false` si solo usas SMB.

Consulta [SECURITY.md](SECURITY.md) para mas detalles.

## Clonado A Discos Mas Grandes

Si clonas una instalacion a un disco mas grande, revisa [CLONING.md](CLONING.md)
para expandir `/home`.

## Contribuir

Lee [CONTRIBUTING.md](CONTRIBUTING.md), ejecuta las pruebas disponibles y abre
un pull request con cambios acotados.

## Licencia

Este proyecto esta bajo licencia MIT. Consulta [LICENSE](LICENSE).

## Creditos

- Arch Linux.
- YARG.
- Cage.
- foot.
- Plymouth.
- PipeWire.
- Samba.
- BATS.
