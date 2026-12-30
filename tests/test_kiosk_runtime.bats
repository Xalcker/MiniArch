#!/usr/bin/env bats

# Pruebas de lib/kiosk_runtime.sh: prologo del wrapper, menu de mantenimiento y
# unidad systemd compartidos por los kioscos YARG, Clone Hero y RPCS3.

setup() {
    export LOG_FILE="$BATS_TEST_TMPDIR/install.log"
    source lib/common.sh
    source lib/kiosk_runtime.sh
    STUBS="$BATS_TEST_TMPDIR/stubs"
    mkdir -p "$STUBS"
}

stub() { # nombre cuerpo
    printf '#!/usr/bin/env bash\n%s\n' "$2" > "$STUBS/$1"
    chmod +x "$STUBS/$1"
}

# --- prologo del wrapper -----------------------------------------------------

@test "el prologo es Bash valido, sin marcadores y usa la etiqueta de la app" {
    kiosk_wrapper_prelude run-yarg /home/k false > "$BATS_TEST_TMPDIR/p.sh"
    bash -n "$BATS_TEST_TMPDIR/p.sh"
    ! grep -q '__KIOSK_[A-Z]*__' "$BATS_TEST_TMPDIR/p.sh"
    grep -Fq 'echo "run-yarg: iniciado como' "$BATS_TEST_TMPDIR/p.sh"
    grep -Fq 'HOME="${HOME:-/home/k}"' "$BATS_TEST_TMPDIR/p.sh"
    ! grep -Fq 'run-rpcs3' "$BATS_TEST_TMPDIR/p.sh"
}

@test "el prologo activa el render por software solo cuando se pide" {
    kiosk_wrapper_prelude run-x /home/k true > "$BATS_TEST_TMPDIR/sw.sh"
    echo 'echo "$LIBGL_ALWAYS_SOFTWARE|$GALLIUM_DRIVER"' >> "$BATS_TEST_TMPDIR/sw.sh"
    DBUS_SESSION_BUS_ADDRESS="" KIOSK_DBUS_SESSION_STARTED=1 XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" \
        run bash "$BATS_TEST_TMPDIR/sw.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"1|llvmpipe" ]]

    kiosk_wrapper_prelude run-x /home/k false > "$BATS_TEST_TMPDIR/nosw.sh"
    echo 'echo "[${LIBGL_ALWAYS_SOFTWARE:-}]"' >> "$BATS_TEST_TMPDIR/nosw.sh"
    DBUS_SESSION_BUS_ADDRESS="" KIOSK_DBUS_SESSION_STARTED=1 XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" \
        run bash "$BATS_TEST_TMPDIR/nosw.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"[]" ]]
}

@test "dbus_session_is_usable rechaza una direccion ausente o un socket inexistente" {
    eval "$(kiosk_wrapper_prelude run-x /home/k false | sed -n '/^dbus_session_is_usable() {/,/^}/p')"
    DBUS_SESSION_BUS_ADDRESS="" run dbus_session_is_usable
    [ "$status" -eq 1 ]
    DBUS_SESSION_BUS_ADDRESS="unix:path=$BATS_TEST_TMPDIR/no-existe,guid=1" run dbus_session_is_usable
    [ "$status" -eq 1 ]
}

@test "start_kiosk_audio arranca pipewire, wireplumber y pipewire-pulse en ese orden" {
    local order="$BATS_TEST_TMPDIR/order"
    stub pipewire "echo pipewire >> '$order'; touch \"\$XDG_RUNTIME_DIR/pipewire-0\"; sleep 3"
    stub wireplumber "echo wireplumber >> '$order'; sleep 3"
    stub pipewire-pulse "echo pipewire-pulse >> '$order'; sleep 3"
    stub pgrep 'exit 1'
    stub pactl 'echo "0 sink-falso"'

    {
        kiosk_wrapper_prelude run-x /home/k false
        echo 'start_kiosk_audio Prueba'
    } > "$BATS_TEST_TMPDIR/a.sh"

    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run timeout 20 bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    [ "$(cat "$order")" = $'pipewire\nwireplumber\npipewire-pulse' ]
}

@test "start_kiosk_audio avisa con el nombre de la app si no hay sink" {
    stub pgrep 'exit 0'
    stub pactl 'exit 0'
    {
        kiosk_wrapper_prelude run-x /home/k false
        echo 'wait_for_path() { return 0; }'
        echo 'wait_for_pulse_sink() { return 1; }'
        echo 'start_kiosk_audio "Clone Hero"'
    } > "$BATS_TEST_TMPDIR/a.sh"

    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"antes de iniciar Clone Hero."* ]]
}

@test "start_kiosk_audio fija el volumen con wpctl cuando el prologo lo recibe" {
    local calls="$BATS_TEST_TMPDIR/wpctl"
    stub pgrep 'exit 0'
    stub pactl 'echo "0 sink-falso"'
    stub wpctl "echo \"\$*\" >> '$calls'"
    {
        kiosk_wrapper_prelude run-x /home/k false 0.8
        echo 'wait_for_path() { return 0; }'
        echo 'start_kiosk_audio Prueba'
    } > "$BATS_TEST_TMPDIR/a.sh"

    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    grep -q 'set-mute @DEFAULT_AUDIO_SINK@ 0' "$calls"
    grep -q 'set-volume @DEFAULT_AUDIO_SINK@ 0.8' "$calls"
}

@test "start_kiosk_audio no toca el volumen si el prologo no recibe uno" {
    local calls="$BATS_TEST_TMPDIR/wpctl"
    stub pgrep 'exit 0'
    stub pactl 'echo "0 sink-falso"'
    stub wpctl "echo llamado >> '$calls'"
    {
        kiosk_wrapper_prelude run-x /home/k false
        echo 'wait_for_path() { return 0; }'
        echo 'start_kiosk_audio Prueba'
    } > "$BATS_TEST_TMPDIR/a.sh"

    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    [ ! -e "$calls" ]
}

@test "validate_kiosk_audio_volume acepta de 0 a 1 o vacio y rechaza el resto" {
    validate_kiosk_audio_volume V ""
    validate_kiosk_audio_volume V 1.0
    validate_kiosk_audio_volume V 0.5
    run validate_kiosk_audio_volume V 1.5
    [ "$status" -eq 1 ]
    run validate_kiosk_audio_volume V abc
    [ "$status" -eq 1 ]
}

@test "start_kiosk_audio fuerza el cuantum de PipeWire solo si el prologo recibe uno" {
    local calls="$BATS_TEST_TMPDIR/pwmeta"
    stub pgrep 'exit 0'
    stub pactl 'echo "0 sink-falso"'
    stub pw-metadata "echo \"\$*\" >> '$calls'"
    {
        kiosk_wrapper_prelude run-x /home/k false "" 128
        echo 'wait_for_path() { return 0; }'
        echo 'start_kiosk_audio Prueba'
    } > "$BATS_TEST_TMPDIR/a.sh"
    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    grep -q 'settings 0 clock.force-quantum 128' "$calls"

    rm -f "$calls"
    {
        kiosk_wrapper_prelude run-x /home/k false "" ""
        echo 'wait_for_path() { return 0; }'
        echo 'start_kiosk_audio Prueba'
    } > "$BATS_TEST_TMPDIR/b.sh"
    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/b.sh"
    [ "$status" -eq 0 ]
    [ ! -e "$calls" ]
}

@test "validate_kiosk_pipewire_quantum acepta de 32 a 2048 o vacio y rechaza el resto" {
    validate_kiosk_pipewire_quantum Q ""
    validate_kiosk_pipewire_quantum Q 128
    validate_kiosk_pipewire_quantum Q 32
    validate_kiosk_pipewire_quantum Q 2048
    run validate_kiosk_pipewire_quantum Q 16
    [ "$status" -eq 1 ]
    run validate_kiosk_pipewire_quantum Q 4096
    [ "$status" -eq 1 ]
    run validate_kiosk_pipewire_quantum Q abc
    [ "$status" -eq 1 ]
}

# --- zram -----------------------------------------------------------------------

@test "validate_kiosk_zram acepta true/false y un tope numerico de 256 o mas" {
    ZRAM_ENABLED=true ZRAM_MAX_MB=4096 validate_kiosk_zram
    ZRAM_ENABLED=false ZRAM_MAX_MB=256 validate_kiosk_zram
    ZRAM_ENABLED=quizas ZRAM_MAX_MB=4096 run validate_kiosk_zram
    [ "$status" -eq 1 ]
    ZRAM_ENABLED=true ZRAM_MAX_MB=128 run validate_kiosk_zram
    [ "$status" -eq 1 ]
    ZRAM_ENABLED=true ZRAM_MAX_MB=mucho run validate_kiosk_zram
    [ "$status" -eq 1 ]
}

@test "configure_kiosk_zram escribe zram-generator y baja la prioridad del swap de disco" {
    export INSTALL_ROOT="$BATS_TEST_TMPDIR/root"
    mkdir -p "$INSTALL_ROOT/etc"
    printf '%s\n' \
        '# /dev/sda2' \
        'UUID=aaaa	/         	ext4      	rw,relatime	0 1' \
        '# /dev/sda3' \
        'UUID=bbbb	none      	swap      	defaults  	0 0' > "$INSTALL_ROOT/etc/fstab"

    ZRAM_ENABLED=true ZRAM_MAX_MB=2048 run configure_kiosk_zram
    [ "$status" -eq 0 ]

    local conf="$INSTALL_ROOT/etc/systemd/zram-generator.conf"
    grep -qx '\[zram0\]' "$conf"
    grep -qx 'zram-size = min(ram / 2, 2048)' "$conf"
    grep -qx 'compression-algorithm = zstd' "$conf"
    grep -qx 'swap-priority = 100' "$conf"
    grep -q 'swap.*defaults,pri=10' "$INSTALL_ROOT/etc/fstab"
    # La raiz no se toca
    grep -q 'ext4.*rw,relatime' "$INSTALL_ROOT/etc/fstab"
}

@test "configure_kiosk_zram es idempotente con la prioridad y no hace nada con ZRAM_ENABLED=false" {
    export INSTALL_ROOT="$BATS_TEST_TMPDIR/root"
    mkdir -p "$INSTALL_ROOT/etc"
    printf 'UUID=bbbb\tnone\tswap\tdefaults\t0 0\n' > "$INSTALL_ROOT/etc/fstab"

    ZRAM_ENABLED=true configure_kiosk_zram
    ZRAM_ENABLED=true configure_kiosk_zram
    [ "$(grep -o 'pri=10' "$INSTALL_ROOT/etc/fstab" | wc -l)" -eq 1 ]

    rm -rf "$INSTALL_ROOT/etc/systemd"
    ZRAM_ENABLED=false run configure_kiosk_zram
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitido"* ]]
    [ ! -e "$INSTALL_ROOT/etc/systemd/zram-generator.conf" ]
}

@test "las tres rutas validan y configuran zram, y el paquete esta en la instalacion base" {
    for f in install-cage-yarg.sh install-cage-clonehero.sh install-cage-rpcs3.sh; do
        grep -Fq 'validate_kiosk_zram || return 1' "$f"
        grep -Fq 'configure_kiosk_zram' "$f"
        grep -q '^ZRAM_ENABLED=' "$f"
    done
    grep -Fq 'zram-generator' lib/cage.sh
    grep -q '^ZRAM_ENABLED=' .env.example
    grep -q '^ZRAM_MAX_MB=' .env.example
}

# --- atajo de salida compartido ----------------------------------------------

@test "install_kiosk_exit_hotkey no instala nada con false" {
    run install_kiosk_exit_hotkey false YARG
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitido (YARG_EXIT_HOTKEY=false)"* ]]
}

@test "start_kiosk_exit_hotkey pasa los procesos objetivo al script" {
    local calls="$BATS_TEST_TMPDIR/hk"
    stub pgrep 'exit 1'
    stub python3 "echo \"\$*\" >> '$calls'"
    {
        kiosk_wrapper_prelude run-x /home/k false
        echo 'wait_for_path() { return 0; }'
        echo 'start_kiosk_exit_hotkey /opt/YARG/ proceso'
        echo 'wait'
    } > "$BATS_TEST_TMPDIR/a.sh"
    # El script solo arranca si existe: se sustituye la ruta fija por una de prueba.
    sed -i "s|/usr/local/bin/kiosk-exit-hotkey.py|$BATS_TEST_TMPDIR/kiosk-exit-hotkey.py|" "$BATS_TEST_TMPDIR/a.sh"
    touch "$BATS_TEST_TMPDIR/kiosk-exit-hotkey.py"

    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" KIOSK_DBUS_SESSION_STARTED=1 \
        run bash "$BATS_TEST_TMPDIR/a.sh"
    [ "$status" -eq 0 ]
    grep -q "kiosk-exit-hotkey.py /opt/YARG/ proceso" "$calls"
}

@test "el atajo de salida distingue rutas (-f con prefijo) de nombres exactos (-x)" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    local script="$BATS_TEST_TMPDIR/kiosk-exit-hotkey.py"
    printf '%s\n' "$KIOSK_EXIT_HOTKEY_TEMPLATE" > "$script"

    run python3 - "$script" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("hotkey", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
assert m.match_args("/opt/YARG/") == ["-f", "^/opt/YARG/"]
assert m.match_args("rpcs3") == ["-x", "rpcs3"]
PY
    [ "$status" -eq 0 ]
}

# --- rendimiento y updaters compartidos -----------------------------------------

@test "las tres rutas usan configure_kiosk_performance y no quedan copias propias" {
    grep -Fq 'configure_kiosk_performance YARG' install-cage-yarg.sh
    grep -Fq 'configure_kiosk_performance "Clone Hero"' install-cage-clonehero.sh
    grep -Fq 'configure_kiosk_performance RPCS3' install-cage-rpcs3.sh
    run grep -rn 'configure_yarg_performance\|configure_clonehero_performance\|configure_rpcs3_performance' lib install-cage-*.sh
    [ "$status" -ne 0 ]
}

@test "update-yarg y update-clonehero no descargan si ya esta la ultima version y aceptan --force" {
    for f in lib/yarg.sh lib/clonehero.sh; do
        grep -Fq 'URL_MARK=' "$f"
        grep -Fq -- '--force' "$f"
        grep -Fq '.install-url' "$f"
    done
}

@test "YARG y Clone Hero exigen un disco minimo configurable" {
    grep -Fq 'check_disk "$DISK_DEVICE" "$YARG_MIN_DISK_GB"' install-cage-yarg.sh
    grep -Fq 'check_disk "$DISK_DEVICE" "$CLONEHERO_MIN_DISK_GB"' install-cage-clonehero.sh
    grep -q '^YARG_MIN_DISK_GB=' .env.example
    grep -q '^CLONEHERO_MIN_DISK_GB=' .env.example
}

# --- menu de mantenimiento ---------------------------------------------------

@test "el menu es Bash valido, sin marcadores, con titulo y subrayado del mismo largo" {
    kiosk_menu_script "Clone Hero" "Volver a Clone Hero" "Actualizar Clone Hero" /usr/local/bin/update-clonehero \
        > "$BATS_TEST_TMPDIR/m.sh"
    bash -n "$BATS_TEST_TMPDIR/m.sh"
    ! grep -q '__KIOSK_[A-Z_]*__' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq 'Menu de mantenimiento Clone Hero' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '================================' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '5) Volver a Clone Hero' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '6) Actualizar Clone Hero' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '7) Reiniciar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '8) Apagar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fq 'UPDATE_COMMAND="/usr/local/bin/update-clonehero"' "$BATS_TEST_TMPDIR/m.sh"
}

@test "una opcion extra desplaza actualizar, reiniciar y apagar" {
    kiosk_menu_script RPCS3 "Volver al juego" "Actualizar RPCS3" /usr/local/bin/update-rpcs3 \
        --extra-label "Abrir RPCS3" --extra-code '            echo extra' > "$BATS_TEST_TMPDIR/m.sh"
    bash -n "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '6) Abrir RPCS3' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '7) Actualizar RPCS3' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '8) Reiniciar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '9) Apagar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
}

@test "kiosk_menu_script rechaza opciones desconocidas" {
    run kiosk_menu_script A B C D --nada x
    [ "$status" -eq 1 ]
}

# Ejecuta el menu generado con una opcion y registra los comandos con sudo.
run_menu() { # opcion [args de kiosk_menu_script...]
    local option="$1"
    shift
    kiosk_menu_script "$@" > "$BATS_TEST_TMPDIR/m.sh"
    stub clear 'true'
    stub sudo 'echo "sudo $*" >> "$BATS_TEST_TMPDIR/calls"'
    : > "$BATS_TEST_TMPDIR/calls"
    PATH="$STUBS:$PATH" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR" \
        run bash "$BATS_TEST_TMPDIR/m.sh" <<< "$option"
}

@test "el menu reinicia el servicio con la opcion 7 y apaga con la 8" {
    run_menu 7 YARG "Volver a YARG" "Actualizar YARG Stable" /usr/local/bin/update-yarg
    [ "$status" -eq 0 ]
    grep -Fxq 'sudo systemctl restart cage-kiosk.service' "$BATS_TEST_TMPDIR/calls"

    run_menu 8 YARG "Volver a YARG" "Actualizar YARG Stable" /usr/local/bin/update-yarg
    [ "$status" -eq 0 ]
    grep -Fxq 'sudo systemctl poweroff' "$BATS_TEST_TMPDIR/calls"
}

@test "la opcion de actualizar llama al comando indicado" {
    stub update-app 'exit 0'
    # 6 = actualizar, Enter para la pausa y 5 para volver.
    run_menu $'6\n\n5' App "Volver" "Actualizar App" "$STUBS/update-app"
    [ "$status" -eq 0 ]
    grep -Fxq "sudo $STUBS/update-app" "$BATS_TEST_TMPDIR/calls"
}

@test "la opcion extra y su setup se ejecutan en el menu" {
    run_menu 6 RPCS3 "Volver al juego" "Actualizar RPCS3" /usr/local/bin/update-rpcs3 \
        --setup 'GUI_FLAG="$XDG_RUNTIME_DIR/gui-flag"' \
        --extra-label "Abrir RPCS3" --extra-code '            touch "$GUI_FLAG"
            exit 0'
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/gui-flag" ]
}

# --- servicio systemd --------------------------------------------------------

@test "la unidad de cage-kiosk.service usa usuario, uid y wrapper indicados" {
    run kiosk_service_unit "Kiosk YARG con Cage" /usr/local/bin/run-yarg.sh player 1001
    [ "$status" -eq 0 ]
    [[ "$output" == *"Description=Kiosk YARG con Cage"* ]]
    [[ "$output" == *"User=player"* ]]
    [[ "$output" == *"Environment=XDG_RUNTIME_DIR=/run/user/1001"* ]]
    [[ "$output" == *"ExecStart=/usr/bin/dbus-run-session -- /usr/local/bin/run-yarg.sh"* ]]
    [[ "$output" == *"ExecStartPre=+/usr/bin/chown player:player /run/user/1001"* ]]
    [[ "$output" != *"LimitMEMLOCK"* ]]
}

@test "las lineas extra de la unidad quedan dentro de [Service]" {
    kiosk_service_unit "Kiosk RPCS3 con Cage" /usr/local/bin/run-rpcs3.sh k 1000 "LimitMEMLOCK=infinity" \
        > "$BATS_TEST_TMPDIR/u"
    local service_line extra_line install_line
    service_line=$(grep -n '^\[Service\]' "$BATS_TEST_TMPDIR/u" | cut -d: -f1)
    extra_line=$(grep -n '^LimitMEMLOCK=infinity$' "$BATS_TEST_TMPDIR/u" | cut -d: -f1)
    install_line=$(grep -n '^\[Install\]' "$BATS_TEST_TMPDIR/u" | cut -d: -f1)
    [ "$service_line" -lt "$extra_line" ]
    [ "$extra_line" -lt "$install_line" ]
}

@test "los instaladores cargan kiosk_runtime.sh y ningun modulo redefine el servicio" {
    local s
    for s in yarg clonehero rpcs3; do
        grep -Fq 'source "$SCRIPT_DIR/lib/kiosk_runtime.sh"' install-cage-$s.sh
        bash -n install-cage-$s.sh
    done
    ! grep -Fq 'cat > /mnt/etc/systemd/system/cage-kiosk.service' lib/cage.sh lib/clonehero.sh lib/rpcs3.sh
}

@test "varias opciones extra se numeran en orden antes de actualizar" {
    kiosk_menu_script RPCS3 "Volver" "Actualizar RPCS3" /usr/local/bin/update-rpcs3 \
        --extra-label "Uno" --extra-code '            echo uno' \
        --extra-label "Dos" --extra-code '            echo dos' > "$BATS_TEST_TMPDIR/m.sh"
    bash -n "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '6) Uno' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '7) Dos' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '8) Actualizar RPCS3' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '9) Reiniciar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
    grep -Fxq '10) Apagar Kiosko' "$BATS_TEST_TMPDIR/m.sh"
}

# --- arranque, microcodigo y TRIM ---------------------------------------------

@test "cage-kiosk.service no espera a la red para abrir la app" {
    run kiosk_service_unit "Kiosk YARG con Cage" /usr/local/bin/run-yarg.sh player 1001
    [ "$status" -eq 0 ]
    [[ "$output" == *"After=systemd-user-sessions.service"* ]]
    [[ "$output" != *"network-online.target"* ]]
    ! grep -q 'network-online.target' install-cage-kiosk.sh
}

@test "los dos sistemas base instalan el microcodigo de AMD y de Intel" {
    grep -Eq '^[[:space:]]+amd-ucode intel-ucode$' lib/cage.sh
    grep -Eq '^[[:space:]]+amd-ucode intel-ucode$' install-cage-kiosk.sh
}

@test "configure_kiosk_performance habilita fstrim.timer y un fallo solo avisa" {
    grep -Fq 'enable_periodic_trim' lib/kiosk_runtime.sh
    grep -Fq 'systemctl enable fstrim.timer' install-cage-kiosk.sh

    arch-chroot() { echo "arch-chroot $*" >> "$BATS_TEST_TMPDIR/trim.log"; }
    run_quiet() { "$@"; }
    log() { echo "$*"; }
    run enable_periodic_trim
    [ "$status" -eq 0 ]
    grep -Fxq 'arch-chroot /mnt systemctl enable fstrim.timer' "$BATS_TEST_TMPDIR/trim.log"

    arch-chroot() { return 1; }
    run enable_periodic_trim
    [ "$status" -eq 0 ]
    [[ "$output" == *"no se pudo habilitar fstrim.timer"* ]]
}

# Carga una sola funcion del menu generado y ejecuta los comandos dados.
run_menu_function() { # funcion comandos
    kiosk_menu_script YARG "Volver a YARG" "Actualizar YARG Stable" /usr/local/bin/update-yarg \
        > "$BATS_TEST_TMPDIR/m.sh"
    sed -n "/^$1() {\$/,/^}\$/p" "$BATS_TEST_TMPDIR/m.sh" > "$BATS_TEST_TMPDIR/fn.sh"
    [ -s "$BATS_TEST_TMPDIR/fn.sh" ]
    PATH="$STUBS:$PATH" run bash -c "set -euo pipefail; source '$BATS_TEST_TMPDIR/fn.sh'; $2"
}

@test "el menu saca las IPs de ip: el hostname de Arch no tiene -I" {
    stub hostname 'if [[ "${1:-}" == "-I" ]]; then echo "hostname: invalid option" >&2; exit 64; fi; echo minirb3'
    stub ip 'echo "2: wlp6s0    inet 192.168.0.74/24 brd 192.168.0.255 scope global wlp6s0"'
    run_menu_function show_hostname_ips 'echo "IPs: $(show_hostname_ips)"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"IPs: 192.168.0.74"* ]]
}

@test "salir del shell de mantenimiento con error no cierra el menu" {
    stub clear 'true'
    run_menu_function open_shell 'SHELL=/bin/false; open_shell; echo "sigue en el menu"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"sigue en el menu"* ]]
}

@test "el descargador de canciones conserva el ZIP si la extraccion falla" {
    for f in lib/yarg.sh lib/clonehero.sh; do
        grep -Fq 'if unzip -o "\$target" -d "\$SONGS_DIR"; then' "$f"
        grep -Fq 'Fallo la extraccion; se conserva \$target' "$f"
    done
}
