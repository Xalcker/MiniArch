# Changelog

Todos los cambios notables en este proyecto se documentan en este archivo.

El formato sigue la idea de Keep a Changelog y el proyecto usara versionado
semantico cuando se publiquen releases formales (todavia no hay tags ni
releases publicados).

## [No Publicado]

### Agregado

Caminos de instalacion:

- Camino Cage/Rock Band 3 recompilado (`install-cage-rb3-recomp.sh`,
  `lib/rb3_recomp.sh`): deja el kiosko listo para recibir por SMB o SSH Rock Band 3
  (Xbox 360) recompilado con ReXGlue en otra PC. El comando `rb3-recomp` valida la
  copia con `SHA256SUMS`, la activa conservando la version anterior y arma Vanilla y
  Deluxe con enlaces duros. Incluye share Samba `RB3-Recomp` con password, pantalla
  de espera con lo que falta, menu de mantenimiento (resolucion, suavizado, FSR, idioma del juego, jugadores y
  perfiles, instrumentos MIDI, microfonos y volumen) y fondo de arranque opcional
  sacado de tu copia del juego (`assets/rb3recomp_1080p.png`, sin versionar).
- Camino Cage/RPCS3 (`install-cage-rpcs3.sh`, `lib/rpcs3.sh`): Arch Linux + Cage
  + RPCS3 (AppImage extraido a `/opt/RPCS3`, sin FUSE) con arranque directo de
  Rock Band 3. La primera vez abre la GUI de RPCS3 para instalar firmware, juego
  y controles; despues el wrapper `run-rpcs3.sh` busca el juego por el titulo de
  su `PARAM.SFO` (o `RPCS3_GAME_PATH`) en la carpeta de juegos, `dev_hdd0/disc` y
  `dev_hdd0/game`, y lo lanza con `--no-gui`. Incluye share Samba `RPCS3-Games`,
  descarga opcional del firmware, `update-rpcs3` con reemplazo atomico, menu de
  mantenimiento, `LimitMEMLOCK=infinity` y `RPCS3_MIN_DISK_GB` (32 GB).
- Camino Cage/Clone Hero (`install-cage-clonehero.sh`, `lib/clonehero.sh`):
  descarga desde releases de `clonehero-game/releases`, updater
  `update-clonehero`, wrapper `run-clonehero.sh`, share Samba `CloneHero-Songs` y
  descargador de canciones `download-clonehero-songs.sh` (usa `links.csv`).
- Camino Cage/YARG (`install-cage-yarg.sh`, `lib/cage.sh`, `lib/yarg.sh`): YARG
  stable fijo, latest estable desde `YARC-Official/YARG` o nightly desde
  `YARC-Official/YARG-BleedingEdge`; `YARG_SONGS_DIR` y
  `YARG_PERSISTENT_DATA_DIR`; share Samba `YARG-Songs`; DBus de sesion desde
  `cage-kiosk.service` y PipeWire ordenado desde `run-yarg.sh`; `update-yarg`
  respeta `YARG_RELEASE_CHANNEL`; descargador de canciones
  `download-yarg-songs.sh`.
- Camino minimal `install-cage-kiosk.sh` (Cage + foot, sin juego).

Configuracion y experiencia de instalacion:

- Modo asistido en los instaladores: sin `.env` preguntan usuario, passwords,
  hostname, zona horaria, SSH, Plymouth, NVIDIA, canal y resolucion.
- Seleccion de resolucion (`YARG_RESOLUTION` y `CLONEHERO_RESOLUTION`: `4k`,
  `2k`, `1080p`, `720p` o `ask`) y render por software opcional
  (`YARG_FORCE_SOFTWARE_RENDER`, `CLONEHERO_FORCE_SOFTWARE_RENDER`).
- `YARG_EXIT_MENU` y `CLONEHERO_EXIT_MENU` (`always`, `restart`, `never`) para
  decidir que pasa al cerrar el juego, y `RPCS3_EXIT_MENU` en RPCS3.
- Imagen de Plymouth por camino y resolucion (`select_plymouth_image`, assets
  `yarg_*`, `clonehero_*` y `plymouth-image_*`, con `PLYMOUTH_TARGET_RESOLUTION`).
- Cursor personalizado `MiniArchPick` (guitar pick) generado con `xcursorgen`.
- El cursor se oculta en los juegos tras `CURSOR_HIDE_SECONDS` segundos sin moverse
  (3 por defecto) y al teclear en los menus de `foot`.
- Opcion de actualizacion en el menu de mantenimiento: `Actualizar YARG Stable`
  o `Actualizar YARG Nightly`, `Actualizar Clone Hero` y `Actualizar RPCS3`.
- Selector de disco con lista de discos, etiqueta de USB/removibles y
  confirmacion escribiendo `INSTALAR`.
- Paquetes `mc` (Midnight Commander) e `inetutils` (comando `hostname`) en el
  sistema base de los caminos Cage.
- `ESP_SIZE`, `ROOT_SIZE` y `SWAP_SIZE` configurables, y `check_disk` con minimo
  opcional en GB (por defecto 16).
- `NVIDIA_SKIP_GPU_CHECK` para omitir la deteccion de GPU NVIDIA.
- Scripts `scripts/clone-miniarch.sh` y `scripts/expand-home.sh`: clonado de
  disco, cambio de UUIDs/GUIDs, reparacion de `fstab` (`--repair-fstab`), GRUB
  UEFI en modo removable y expansion de `/home`.

Seguridad del disco:

- El selector oculta y rechaza el disco del que arranco el ISO live
  (`live_boot_disk`), y `prepare_disk_for_install` desactiva swap, desmonta,
  detiene LVM/RAID heredados y borra firmas (`wipefs`, `sgdisk --zap-all`)
  antes de particionar, en los cuatro instaladores.

Infraestructura:

- CI en GitHub Actions (`.github/workflows/ci.yml`): `bash -n`, `shellcheck -S
  warning`, `bats tests/` y `scripts/check-encoding.sh`, que falla si aparece un
  BOM, doble codificacion UTF-8 o finales de linea CRLF.
- Pruebas nuevas: `test_common`, `test_env_loader`, `test_disk_safety`,
  `test_partition_sizes`, `test_nvidia`, `test_rpcs3`, `test_repo_hygiene`,
  `test_docs` (coherencia de la documentacion con el repo), `test_assets` y
  `test_song_paths_and_menu`.
- `.gitattributes` para mantener LF en scripts, pruebas y documentos.
- Mejoras de RPCS3 compartidas con YARG y Clone Hero en `lib/kiosk_runtime.sh`:
  salida de audio por HDMI con regla de WirePlumber y volumen al arrancar
  (`*_AUDIO_OUTPUT`, `*_AUDIO_VOLUME`), cuantum de PipeWire para bajar la latencia
  (`*_PIPEWIRE_QUANTUM`, 128 por defecto), atajo Ctrl+Alt+Q para cerrar la app
  (`*_EXIT_HOTKEY`, script comun `kiosk-exit-hotkey.py`), disco minimo por ruta
  (`YARG_MIN_DISK_GB` y `CLONEHERO_MIN_DISK_GB`, 32 GB) y updaters que no descargan
  si ya esta la ultima version (`update-yarg --force`, `update-clonehero --force`).
- `configure_kiosk_performance`: una sola implementacion de limites de tiempo real,
  swappiness y cpupower para las tres rutas (antes copiada en cada una).
- zram (`zram-generator`) en YARG, Clone Hero y RPCS3: swap comprimido en RAM por
  delante del swap de disco (prioridad 10), `vm.swappiness=100` y
  `ZRAM_ENABLED` / `ZRAM_MAX_MB`.
- Menu de mantenimiento de RPCS3: opcion para descargar Rock Band 3 Deluxe,
  descomprimirlo en el home e instalarlo con `rpcs3 --headless --installpkg`
  (`install-rb3dx`, `lib/rpcs3.sh`), y opcion para aplicar el parche contra el
  teletransporte de MiloHax (`RB3DX_TELEPORT_FIX_URL`; solo juego en carpeta, no
  `.iso`). `kiosk_menu_script` admite ahora varios pares `--extra-label` /
  `--extra-code`.

### Cambiado

- `cage-kiosk.service` ya no espera a `network-online.target`: la app abre sin esperar a
  la red (con WiFi eran unos 5 segundos mas de arranque).
- Se instalan `amd-ucode` e `intel-ucode`: el hook `microcode` del initramfs estaba
  activo pero sin paquete, asi que la CPU arrancaba con el microcodigo del firmware.
- Se habilita `fstrim.timer` (TRIM semanal para SSD y NVMe).
- Wrapper, menu de mantenimiento y `cage-kiosk.service` de YARG, Clone Hero y
  RPCS3 unificados en `lib/kiosk_runtime.sh` (#28): antes eran tres copias casi
  identicas. El wrapper de YARG ahora tambien fija `HOME`, y el
  menu de RPCS3 gana el respaldo de `nmcli` para el WiFi; el resto del
  comportamiento no cambia.
- Documentacion de `assets/` reescrita para describir el flujo real:
  seleccion de la imagen de Plymouth por camino y resolucion, y generacion del
  tema de cursor `MiniArchPick` a partir de un PNG (`xcursorgen`, punto activo
  fijo en 23,8). `assets/create-example-assets.sh` ahora acepta `ANCHOxALTO`,
  soporta `magick` y `convert`, y ya no genera un tema X11 completo.
- Los specs del instalador OpenBox (`.kiro/specs/arch-kiosk-installer/`) se
  archivaron en `docs/historico/instalador-openbox/` con un aviso de que no
  describen el codigo actual.

- Nuevo `lib/common.sh` con el logging, `run_quiet`, los prompts y la limpieza
  ante fallos que estaban copiados en los instaladores.
- `ESP_SIZE`, `ROOT_SIZE` y `SWAP_SIZE` ahora se respetan (antes estaban en
  `.env.example` pero el esquema estaba fijo): se validan (minimos ESP 256M,
  root 4G, swap 512M y 2 GiB libres para `/home`) antes de pedir confirmacion.
- `.env.example` alineado con el codigo: rutas de canciones en
  `/home/${KIOSK_USER}/Songs`, hostname por camino documentado y fallback de
  zona horaria unificado en `America/Phoenix` (antes `lib/finalization.sh` usaba
  `America/Mexico_City`).
- Documentacion alineada con el codigo: README, SECURITY, CLONING y CONTRIBUTING
  cubren los cuatro caminos (wrappers, updaters, shares Samba, troubleshooting).
- README alineado al repositorio oficial `Xalcker/MiniArch`; Cage/YARG queda
  como el camino recomendado para YARG.
- La salida ruidosa de `pacman`, `pacstrap`, `mkfs`, `grub-mkconfig`,
  `mkinitcpio`, `curl` y `unzip` se envia al log por defecto. Use
  `VERBOSE_INSTALL=true` para verla en consola.
- `lib/drivers.sh` instala PipeWire ALSA/Pulse/JACK, WirePlumber, codecs y
  genera `/etc/asound.conf` para que ALSA use PipeWire por defecto.
- Plymouth se trata como opcional en el camino Cage.
- `validate_security_config` permite exigir password de root en los caminos
  Cage.
- El antiguo camino OpenBox fue reemplazado por Cage/foot.
- Rock Band 3 recompilado: `RB3_RECOMP_AUDIO_FRAMES` (256 por defecto) fija el bufer de
  audio de SDL del juego, que abria la salida con 1024 muestras (21 ms) aunque
  PipeWire trabajara a 128.

### Removido

- `assets/cursor/PLACEHOLDER.txt` (el directorio ya incluye el cursor) y la
  configuracion de Kiro `.kiro/specs/arch-kiosk-installer/.config.kiro`.

- `TODO.md`: su unico pendiente (`YARG_FORCE_WAYLAND`) se sigue en el issue #10.
- Funciones sin uso heredadas del instalador OpenBox y sus pruebas:
  `install_base_system`, `configure_chroot`, `install_graphics_drivers`,
  `apply_plymouth_image`, `install_extra_scripts` y `calculate_home_size`.
- `install-arch-kiosk.sh`, `setup-yarg.sh` y `lib/gui.sh`.
- Instaladores Debian/Ubuntu experimentales.
- Bootstrap `bootstrap-arch-live.sh` y la documentacion de `curl | bash`.

### Corregido

- `.env`: todos los booleanos se normalizan al cargar la configuracion (`yes`, `si`,
  `True`, `1`... pasan a `true`/`false`) y un valor que no es booleano detiene la
  instalacion antes de tocar el disco. Antes solo se cubrian los del modo asistido:
  `RPCS3_MIDI_DRUMS=True` contaba como `false` y `SAMBA_GUEST=yes` en Rock Band 3
  recompilado abria el share a invitados.
- `.env`: los booleanos que se preguntan en el modo asistido (`ENABLE_SSH`,
  `ENABLE_PLYMOUTH`, render por software, overlay de RPCS3) aceptan `yes`, `si`, `1`,
  `no`... y un valor que no es booleano detiene la instalacion; antes `yes` contaba
  como `false` sin aviso. Se acepta un `.env` con BOM UTF-8.
- Los instaladores ya no entran en un bucle infinito al pedir una contrasena sin
  entrada interactiva (por ejemplo, lanzados con una tuberia).
- `scripts/clone-miniarch.sh`: si falla o se interrumpe, desmonta lo que habia montado
  y, si la particion EFI quedo vacia a medio cambio de UUID, avisa donde esta su
  respaldo. Ofrece dar identidad propia al clon (hostname, `machine-id` y llaves SSH).
  `CLONING.md`: la seccion manual ahora regenera GRUB.
- Clone Hero `latest`: instalaba una PTB vieja porque los releases actuales publican
  `Linux.x86_64-Standalone.tar` (sin comprimir) y el filtro no lo aceptaba. Ahora se
  acepta `.tar` y se consulta `/releases/latest`. Los kioskos ya instalados conservan
  la URL anterior en `/usr/local/bin/update-clonehero`.
- `scripts/clone-miniarch.sh`: ya no reutiliza el mapa de ddrescue de un clon anterior
  (podia terminar sin copiar nada), no aborta a medias cuando `e2fsck` corrige errores,
  exige discos completos, resuelve rutas `/dev/disk/by-id` y vuelve a preguntar ante
  una respuesta mal tecleada. `scripts/expand-home.sh` tampoco aborta con `e2fsck` 1.
- Instaladores: el disco destino debe ser un disco completo (antes una particion pasaba
  la validacion y fallaba despues de borrar), y usuario, hostname y zona horaria se
  validan antes de tocar el disco.
- `arch-chroot /mnt command -v ...` nunca funcionaba (`command` es un builtin): GRUB se
  reinstalaba siempre, Plymouth no escalaba la imagen dentro del sistema destino y
  `update-ca-trust` no se ejecutaba. Ahora se usa `chroot_has_command`.
- Menu de mantenimiento: "IPs:" salia vacio (el `hostname` de Arch no tiene `-I`) y
  "Salir a Shell" cerraba el menu si el ultimo comando del shell habia fallado.
- Descargador de canciones (YARG y Clone Hero): conserva el ZIP si la extraccion falla.
- WiFi del live: se omiten las redes con `\` en el nombre (antes se omitian las que
  terminaban en `*`).
- `update-rpcs3`: una extraccion que falla ya no deja un arbol a medias que pueda
  reemplazar la instalacion buena.
- `update-yarg`: en canal `stable` ya no dice "ultima version" y acepta
  `--channel stable-latest` (la variable que sugeria no tenia efecto).
- Particionado: se espera a udev antes de formatear.
- Menu de mantenimiento de RPCS3 y de Rock Band 3 recompilado: la carpeta de red se
  muestra con dos barras al inicio (`\\kiosko\...`); antes salia con una sola.
- Plymouth: el hook se agrega tambien cuando `HOOKS` usa `systemd` en lugar de
  `udev`, y el tema se activa antes de regenerar el initramfs. Antes la imagen
  no entraba en el initramfs y solo se veia un instante al final del arranque.
- Plymouth: la imagen se mantiene hasta que Cage dibuja. Antes Plymouth se cerraba
  varios segundos antes y `cage-kiosk.service` borraba la consola al arrancar.
- `update-rpcs3`: ya no muestra "Failed to utilize FUSE during startup" del runtime
  del AppImage; la extraccion sin FUSE posterior es el camino normal y ese aviso
  parecia un fallo de la actualizacion.
- `install-rb3dx`: RPCS3 aborta (codigo 134) al cerrar tras `--headless --installpkg`
  aunque instale el paquete; ahora se comprueba el resultado por el `PARAM.SFO`
  nuevo en `dev_hdd0/game` en vez de por el codigo de salida.
- El cursor `MiniArchPick` ya no se ve enorme en pantallas de 720p ni tiene el
  punto activo desalineado: el PNG pasa de 50x64 a 25x32 (tamaño del cursor y
  `XCURSOR_SIZE` en 32) y el punto activo queda en la punta de la púa (`32 5 1`,
  antes `64 23 8`, que caía a 13 px de la punta).
- El `.env` ya no se carga con `source` (que ejecutaba su contenido como root y
  rompia con passwords con simbolos): `load_env_file` en `lib/common.sh` lo lee
  como `CLAVE=valor`, sin evaluar valores, con comillas simples/dobles,
  expansion de `${NOMBRE}`, soporte CRLF y rechazo de variables reservadas.
- El instalador ya no instala `nvidia-open` en GPU anteriores a Turing (GTX 10xx
  y anteriores), donde dejaba el equipo sin video: `detect_nvidia_support` lee la
  generacion con `lspci` y `resolve_nvidia_choice` (compartido por los caminos
  YARG, Clone Hero y RPCS3) omite el driver con una advertencia clara. Tambien se
  corrigio el mensaje que decia `nvidia-dkms` cuando se instalaba `nvidia-open`.
- Las rutas de canciones y de datos persistentes de YARG y Clone Hero se
  resuelven despues de preguntar el usuario kiosko; antes quedaban fijas en
  `/home/kiosk/...` si se elegia otro usuario.
- Las canciones de YARG y Clone Hero usan `/home/$KIOSK_USER/Songs` como carpeta
  real (YARG crea `/opt/YARG/Songs` como enlace simbolico de compatibilidad,
  tambien en `update-yarg`; Clone Hero enlaza su carpeta `Songs` hacia esa ruta,
  y los updaters respetan la normalizacion).
- `update-clonehero` y la instalacion de Clone Hero ya no fallan con
  `Directory not empty` al actualizar sobre una instalacion existente; ahora
  combinan los archivos nuevos con `cp -a` en vez de `mv`.
- La suite BATS vuelve a ser ejecutable: se reparo `test_base_install.bats`
  (estaba duplicado y truncado), se quito el BOM y la doble codificacion UTF-8
  de `lib/drivers.sh`, `lib/bootloader.sh`, `lib/customization.sh` y
  `tests/test_customization.bats`, y se alinearon las pruebas con los mensajes,
  paquetes y comandos actuales. `install_grub` acepta `EFI_FIRMWARE_DIR` y las
  pruebas ya no dependen de los discos reales del equipo (`is_block_device`).
- El menu de mantenimiento de YARG y Clone Hero ya no muestra error si el
  comando `hostname` no existe.
- Prompt de canal ahora pide `stable`, `stable-latest` o `nightly`, evitando
  una pregunta confusa de si/no.
- Se removio la dependencia a paquetes de tema Plymouth que podian no existir
  en repositorios actuales.
- Plymouth ya no falla si ImageMagick no esta disponible; copia el PNG sin
  escalar como fallback.
- Plymouth ya no fuerza modulos graficos en `MODULES`, restaura
  `mkinitcpio.conf` si falla `mkinitcpio -P` y evita regenerar initramfs dos
  veces al activar el tema.
- La validacion de disco vacio ya no depende de `grep -c` bajo `pipefail`.
- El wrapper de YARG deja trazas claras en journal antes de iniciar DBus,
  PipeWire y Cage para diagnosticar pantallas negras.
- El camino Cage/YARG ya no instala `pulseaudio-alsa` encima de
  `pipewire-alsa`; despues de multilib reafirma `/etc/asound.conf` hacia
  PipeWire para evitar el error de `pipewire-alsa` al iniciar YARG.
- El wrapper espera a que ALSA `default` pueda abrir audio via PipeWire antes
  de lanzar YARG.
- `cage-kiosk.service` ahora escribe `XDG_RUNTIME_DIR` con el UID real del
  usuario kiosk en vez de usar `%U`, que podia expandirse como root (`0`) en
  los `ExecStartPre` y romper PipeWire/ALSA.

## [1.0.0] - Version Inicial

### Agregado

- Instalacion automatizada de Arch Linux en modo kiosko OpenBox/X11.
- Soporte UEFI con GRUB.
- Plymouth opcional.
- Drivers graficos AMD, Intel, NVIDIA y Mesa.
- Sistema de audio PipeWire.
- Autologin al usuario kiosko.
- Suite inicial de pruebas BATS.
- Estructura modular en `lib/`.
- Assets personalizables para Plymouth y cursor.
- Esquema de particionado GPT/UEFI con ESP, root, swap y home.
