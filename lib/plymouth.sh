#!/bin/bash

if ! declare -F run_quiet >/dev/null; then
    run_quiet() { "$@"; }
fi

################################################################################
# Módulo de Plymouth
#
# Este módulo contiene funciones para instalar y configurar Plymouth, el
# sistema de arranque gráfico que muestra imágenes personalizadas durante
# el boot y shutdown, ocultando todos los mensajes del sistema.
#
# Funciones:
# - install_plymouth(): Instala paquetes de Plymouth
# - create_custom_theme(): Crea un tema personalizado de Plymouth
# - select_plymouth_image(): Elige asset Plymouth por juego/resolucion
# - add_plymouth_hook(): Agrega el hook plymouth a mkinitcpio.conf
# - configure_plymouth_handoff(): Mantiene la imagen hasta que Cage dibuja
# - configure_plymouth(): Configura Plymouth en initramfs y GRUB
################################################################################

################################################################################
# install_plymouth()
#
# Instala los paquetes necesarios de Plymouth.
#
# Precondiciones:
#   - Debe ejecutarse dentro de arch-chroot
#   - Debe existir conexión de red activa
#
# Returns:
#   0 - Si la instalación fue exitosa
#   1 - Si hubo un error durante la instalación
################################################################################
install_plymouth() {
    log "Instalando paquetes de Plymouth"
    
    if ! run_quiet arch-chroot /mnt pacman -S --noconfirm plymouth; then
        log_error "Fallo al instalar paquetes de Plymouth"
        return 1
    fi
    
    log "Paquetes de Plymouth instalados exitosamente"
    return 0
}

################################################################################
# create_custom_theme()
#
# Crea un tema personalizado de Plymouth que soporta imágenes PNG.
# Genera los archivos .plymouth y .script necesarios para el tema.
#
# Arguments:
#   $1 - Nombre del tema (ej: arch-kiosk)
#
# Precondiciones:
#   - Debe ejecutarse dentro de arch-chroot
#   - Plymouth debe estar instalado
#
# Returns:
#   0 - Si el tema fue creado exitosamente
#   1 - Si hubo un error durante la creación
################################################################################
create_custom_theme() {
    local theme_name="$1"
    
    # Verificar que se proporcionó el nombre del tema
    if [[ -z "$theme_name" ]]; then
        log_error "No se especificó el nombre del tema"
        return 1
    fi
    
    local target_theme_dir="/usr/share/plymouth/themes/${theme_name}"
    local theme_dir="/mnt${target_theme_dir}"
    
    log "Creando tema personalizado de Plymouth: $theme_name"
    
    # Crear directorio del tema
    if ! mkdir -p "$theme_dir"; then
        log_error "Fallo al crear directorio del tema: $theme_dir"
        return 1
    fi
    
    log "Generando archivo ${theme_name}.plymouth"
    
    # Crear archivo .plymouth
    cat > "${theme_dir}/${theme_name}.plymouth" << EOF
[Plymouth Theme]
Name=${theme_name}
Description=Custom kiosk theme with image
ModuleName=script

[script]
ImageDir=${target_theme_dir}
ScriptFile=${target_theme_dir}/${theme_name}.script
EOF
    
    if [[ ! -f "${theme_dir}/${theme_name}.plymouth" ]]; then
        log_error "Fallo al crear archivo ${theme_name}.plymouth"
        return 1
    fi
    
    log "Generando archivo ${theme_name}.script"
    
    # Crear archivo .script con soporte para imagen PNG
    cat > "${theme_dir}/${theme_name}.script" << 'EOF'
# Plymouth script para mostrar imagen personalizada

# Cargar la imagen
image = Image("background.png");
sprite = Sprite(image);

# Centrar la imagen en la pantalla
screen_width = Window.GetWidth();
screen_height = Window.GetHeight();
image_width = image.GetWidth();
image_height = image.GetHeight();

sprite.SetX((screen_width - image_width) / 2);
sprite.SetY((screen_height - image_height) / 2);

# Función de actualización (requerida por Plymouth)
fun refresh_callback() {
    # No se necesita actualización para imagen estática
}

Plymouth.SetRefreshFunction(refresh_callback);
EOF
    
    if [[ ! -f "${theme_dir}/${theme_name}.script" ]]; then
        log_error "Fallo al crear archivo ${theme_name}.script"
        return 1
    fi
    
    log "Tema personalizado creado exitosamente en $theme_dir"
    return 0
}

################################################################################
# select_plymouth_image()
#
# Elige la imagen de Plymouth mas especifica disponible para el camino elegido.
# Si PLYMOUTH_IMAGE_PATH se definio explicitamente con una ruta distinta de
# "auto" y del valor historico, se respeta esa ruta.
#
# Arguments:
#   $1 - Prefijo del camino (ej: yarg, clonehero)
#   $2 - Resolucion normalizada (ej: 1080p, 720p)
#   $3 - Ancho destino
#   $4 - Alto destino
#
# Side effects:
#   Actualiza PLYMOUTH_IMAGE_PATH y PLYMOUTH_TARGET_RESOLUTION.
################################################################################
select_plymouth_image() {
    local app_prefix="$1"
    local resolution="$2"
    local width="$3"
    local height="$4"
    local assets_dir="${SCRIPT_DIR:-.}/assets"
    local current_path="${PLYMOUTH_IMAGE_PATH:-auto}"
    local default_path="./assets/plymouth-image.png"
    local selected_path=""
    local candidate

    PLYMOUTH_TARGET_RESOLUTION="${width}x${height}"

    if [[ "$current_path" != "auto" && "$current_path" != "$default_path" ]]; then
        log "Usando PLYMOUTH_IMAGE_PATH configurado: $current_path"
        export PLYMOUTH_IMAGE_PATH PLYMOUTH_TARGET_RESOLUTION
        return 0
    fi

    local -a candidates=(
        "${assets_dir}/${app_prefix}_${resolution}.png"
        "${assets_dir}/${app_prefix}-${resolution}.png"
        "${assets_dir}/${app_prefix}_${width}x${height}.png"
        "${assets_dir}/${app_prefix}-${width}x${height}.png"
        "${assets_dir}/plymouth-image_${resolution}.png"
        "${assets_dir}/plymouth-image-${resolution}.png"
        "${assets_dir}/plymouth-image.png"
    )

    for candidate in "${candidates[@]}"; do
        if [[ -f "$candidate" ]]; then
            selected_path="$candidate"
            break
        fi
    done

    if [[ -n "$selected_path" ]]; then
        PLYMOUTH_IMAGE_PATH="$selected_path"
        log "Imagen Plymouth seleccionada: $PLYMOUTH_IMAGE_PATH (${PLYMOUTH_TARGET_RESOLUTION})"
    else
        PLYMOUTH_IMAGE_PATH="${assets_dir}/plymouth-image.png"
        log "No se encontro asset Plymouth especifico; se intentara usar $PLYMOUTH_IMAGE_PATH"
    fi

    export PLYMOUTH_IMAGE_PATH PLYMOUTH_TARGET_RESOLUTION
}

################################################################################
# add_plymouth_hook()
#
# Agrega el hook plymouth a la linea HOOKS de mkinitcpio.conf: despues de kms
# si existe, o despues de udev o systemd (Arch usa uno u otro segun la version
# de mkinitcpio). No toca los comentarios ni lo agrega dos veces.
#
# Arguments:
#   $1 - Ruta de mkinitcpio.conf
#
# Returns:
#   0 - Si la linea HOOKS incluye plymouth al terminar
#   1 - Si no se pudo agregar
################################################################################
add_plymouth_hook() {
    local config="$1"

    if grep -Eq '^HOOKS=.*\bplymouth\b' "$config"; then
        log "El hook de Plymouth ya está presente en mkinitcpio.conf"
        return 0
    fi

    if grep -Eq '^HOOKS=.*\bkms\b' "$config"; then
        sed -i -E '/^HOOKS=/s/\bkms\b/& plymouth/' "$config"
    else
        sed -i -E '/^HOOKS=/s/\b(udev|systemd)\b/& plymouth/' "$config"
    fi

    if ! grep -Eq '^HOOKS=.*\bplymouth\b' "$config"; then
        log_error "No se pudo agregar el hook de Plymouth a $config"
        return 1
    fi
}

################################################################################
# configure_plymouth_handoff()
#
# Mantiene la imagen de Plymouth en pantalla hasta que Cage dibuja:
# - Plymouth usa simpledrm, sin esperar al controlador de la tarjeta de video.
# - cage-kiosk.service no reinicia tty1 al arrancar, porque eso borra la imagen;
#   Plymouth suelta la pantalla (deactivate) pero sigue abierto.
# - plymouth-quit.service cierra Plymouth cuando Cage ya dibuja, o a los 12 s si
#   el kiosko no arranca.
#
# Debe ejecutarse antes de mkinitcpio: el initramfs incluye plymouthd.conf.
#
# Arguments:
#   $1 - Raiz del sistema instalado (ej: /mnt)
#
# Returns:
#   0 - Si se escribieron los archivos
#   1 - Si hubo un error al escribirlos
################################################################################
configure_plymouth_handoff() {
    local root="$1"
    local config="$root/etc/plymouth/plymouthd.conf"
    local units="$root/etc/systemd/system"

    log "Configurando el relevo de Plymouth a Cage"

    mkdir -p "$root/etc/plymouth" "$units/cage-kiosk.service.d" \
        "$units/plymouth-quit.service.d" || return 1

    if ! grep -qs '^\[Daemon\]' "$config"; then
        printf '[Daemon]\nUseSimpledrm=1\n' >> "$config" || return 1
    elif ! grep -q '^UseSimpledrm=' "$config"; then
        sed -i '0,/^\[Daemon\]/s//&\nUseSimpledrm=1/' "$config" || return 1
    fi

    cat > "$units/cage-kiosk.service.d/20-plymouth.conf" << 'EOF' || return 1
# La consola no se reinicia al arrancar, porque eso borra la imagen de Plymouth.
# Plymouth suelta la pantalla sin cerrarse: su imagen sigue hasta que Cage dibuja.
[Service]
TTYReset=no
TTYVHangup=no
TTYVTDisallocate=no
ExecStartPre=+-/usr/bin/plymouth deactivate
EOF

    cat > "$units/plymouth-quit.service.d/kiosko.conf" << 'EOF' || return 1
# Plymouth se cierra cuando Cage ya dibuja, o a los 12 s si el kiosko no arranca.
[Unit]
After=cage-kiosk.service

[Service]
ExecStartPre=-/bin/sh -c 'for i in $(seq 40); do pgrep -x cage >/dev/null && break; sleep 0.25; done; sleep 2'
ExecStart=
ExecStart=-/usr/bin/plymouth quit --retain-splash
EOF
}

################################################################################
# configure_plymouth()
#
# Configura Plymouth para usar el tema personalizado:
# - Copia y escala la imagen proporcionada a la resolucion destino
# - Actualiza /etc/mkinitcpio.conf para agregar el hook de Plymouth
# - Activa el tema personalizado
# - Mantiene la imagen en pantalla hasta que Cage dibuja
# - Regenera el initramfs, que guarda una copia del tema activo
# - Actualiza GRUB para agregar "splash" al kernel
#
# Arguments:
#   $1 - Nombre del tema (ej: arch-kiosk)
#   $2 - Ruta de la imagen PNG proporcionada por el usuario
#   $3 - Resolucion destino opcional (ej: 1920x1080). Default: 1280x720
#
# Precondiciones:
#   - Debe ejecutarse dentro de arch-chroot
#   - Plymouth debe estar instalado
#   - El tema personalizado debe estar creado
#   - ImageMagick es opcional; si no esta disponible se copia el PNG sin escalar
#
# Returns:
#   0 - Si la configuración fue exitosa
#   1 - Si hubo un error durante la configuración
################################################################################
configure_plymouth() {
    local theme_name="$1"
    local image_path="$2"
    local target_resolution="${3:-1280x720}"
    
    # Verificar argumentos
    if [[ -z "$theme_name" ]]; then
        log_error "No se especificó el nombre del tema"
        return 1
    fi
    
    if [[ -z "$image_path" ]]; then
        log_error "No se especificó la ruta de la imagen"
        return 1
    fi
    
    if [[ ! "$target_resolution" =~ ^[0-9]+x[0-9]+$ ]]; then
        log_error "Resolucion Plymouth invalida: $target_resolution"
        return 1
    fi

    local theme_dir="/mnt/usr/share/plymouth/themes/${theme_name}"
    
    # Verificar que el directorio del tema existe
    if [[ ! -d "$theme_dir" ]]; then
        log_error "El directorio del tema no existe: $theme_dir"
        return 1
    fi
    
    # Verificar que la imagen existe
    if [[ ! -f "$image_path" ]]; then
        log_error "La imagen no existe: $image_path"
        return 1
    fi
    
    log "Copiando imagen al sistema instalado"
    
    # Copiar la imagen al directorio temporal en el chroot
    local temp_image="/mnt/tmp/plymouth-temp.png"
    local target_image="/usr/share/plymouth/themes/${theme_name}/background.png"
    mkdir -p /mnt/tmp
    if ! cp "$image_path" "$temp_image"; then
        log_error "Fallo al copiar imagen al sistema instalado"
        return 1
    fi
    
    log "Preparando imagen de Plymouth (${target_resolution})"
    rm -f "/mnt${target_image}"

    if command -v magick >/dev/null 2>&1; then
        if ! magick "$image_path" -resize "${target_resolution}!" "/mnt${target_image}"; then
            log "Advertencia: No se pudo escalar la imagen con magick del entorno live; se intentara dentro del sistema destino."
            rm -f "/mnt${target_image}"
        fi
    elif command -v convert >/dev/null 2>&1; then
        if ! convert "$image_path" -resize "${target_resolution}!" "/mnt${target_image}"; then
            log "Advertencia: No se pudo escalar la imagen con convert del entorno live; se intentara dentro del sistema destino."
            rm -f "/mnt${target_image}"
        fi
    fi

    if [[ -s "/mnt${target_image}" ]]; then
        :
    elif arch-chroot /mnt command -v magick >/dev/null 2>&1; then
        if ! run_quiet arch-chroot /mnt magick /tmp/plymouth-temp.png -resize "${target_resolution}!" "$target_image"; then
            log "Advertencia: No se pudo escalar la imagen con magick; se copiara sin escalar."
            cp "$temp_image" "/mnt${target_image}"
        fi
    elif arch-chroot /mnt command -v convert >/dev/null 2>&1; then
        if ! run_quiet arch-chroot /mnt convert /tmp/plymouth-temp.png -resize "${target_resolution}!" "$target_image"; then
            log "Advertencia: No se pudo escalar la imagen con convert; se copiara sin escalar."
            cp "$temp_image" "/mnt${target_image}"
        fi
    else
        log "Advertencia: ImageMagick no esta instalado en el sistema destino; se copiara la imagen Plymouth sin escalar."
        cp "$temp_image" "/mnt${target_image}"
    fi

    if [[ ! -s "/mnt${target_image}" ]]; then
        log_error "No se pudo preparar la imagen de Plymouth en /mnt${target_image}"
        rm -f "$temp_image"
        return 1
    fi
    
    # Limpiar archivo temporal
    rm -f "$temp_image"
    
    log "Actualizando /etc/mkinitcpio.conf para habilitar Plymouth"
    
    # Backup del archivo original
    cp /mnt/etc/mkinitcpio.conf /mnt/etc/mkinitcpio.conf.backup
    
    # No se fuerzan modulos graficos en MODULES; mkinitcpio autodetect/kms
    # maneja esto mejor en kernels actuales y evita fallos por modulos ausentes.
    
    if ! add_plymouth_hook /mnt/etc/mkinitcpio.conf; then
        cp /mnt/etc/mkinitcpio.conf.backup /mnt/etc/mkinitcpio.conf
        return 1
    fi
    
    log "Activando tema de Plymouth: $theme_name"
    
    # Va antes de mkinitcpio: el initramfs guarda el tema activo en ese momento.
    if ! run_quiet arch-chroot /mnt plymouth-set-default-theme "$theme_name"; then
        log_error "Fallo al activar tema de Plymouth"
        return 1
    fi
    
    if ! configure_plymouth_handoff /mnt; then
        log "Advertencia: no se pudo configurar el relevo de Plymouth a Cage; la imagen puede cortarse antes."
    fi

    log "Regenerando initramfs con mkinitcpio"
    
    # Regenerar initramfs
    if ! run_quiet arch-chroot /mnt mkinitcpio -P; then
        log_error "Fallo al regenerar initramfs"
        cp /mnt/etc/mkinitcpio.conf.backup /mnt/etc/mkinitcpio.conf
        return 1
    fi
    
    log "Actualizando GRUB para agregar 'splash' al kernel"
    
    local grub_config="/mnt/etc/default/grub"
    
    # Verificar que existe el archivo de configuración de GRUB
    if [[ ! -f "$grub_config" ]]; then
        log_error "El archivo $grub_config no existe"
        return 1
    fi
    
    # Agregar "splash" si no está presente
    if ! grep -q "splash" "$grub_config"; then
        sed -i 's/^\(GRUB_CMDLINE_LINUX_DEFAULT="[^"]*\)"/\1 splash"/' "$grub_config"
    fi
    
    log "Regenerando configuración de GRUB"
    
    # Regenerar configuración de GRUB
    if ! run_quiet arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg; then
        log_error "Fallo al regenerar configuración de GRUB"
        return 1
    fi
    
    log "Plymouth configurado exitosamente"
    return 0
}
