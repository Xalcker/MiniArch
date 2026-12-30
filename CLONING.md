# Guia De Clonacion Del Sistema Kiosko

Si ya tienes una instalacion lista y quieres replicarla a otro disco, puedes
clonar el disco completo desde el live ISO de Arch Linux.

Esto aplica a los cinco caminos (Cage/YARG, Cage/Clone Hero, Cage/RPCS3,
Cage/Rock Band 3 recompilado y
Cage/foot): comparten el mismo esquema de particiones. Es especialmente util
con RPCS3, cuyo juego y cache de shaders ocupan mucho de `/home`.

## Requisitos

- ISO live de Arch Linux.
- Disco origen conectado.
- Disco destino conectado.
- El disco destino debe ser igual o mayor que el origen.
- `gptfdisk` para `sgdisk`.
- `e2fsprogs` para `e2fsck`, `tune2fs` y `resize2fs`.
- `dosfstools` para regenerar la particion EFI si cambias su UUID.
- `arch-install-scripts` para `arch-chroot` (regenerar GRUB en el clon).
- `parted` para expandir `/home`.
- `ddrescue` opcional; si no existe, el script usa `dd`.

Si solo quieres copiar de A hacia B, el script puede clonar con herramientas
basicas del live ISO. Las herramientas anteriores se necesitan cuando eliges
cambiar UUIDs/GUIDs, regenerar GRUB o expandir `/home`.

En Arch live puedes instalarlas con:

```bash
pacman -Sy --needed gptfdisk e2fsprogs dosfstools arch-install-scripts parted util-linux
```

## Flujo Recomendado

Arranca desde el ISO live, entra al repo y ejecuta:

```bash
sudo bash scripts/clone-miniarch.sh
```

El script:

- Lista discos detectados.
- Pregunta origen y destino.
- Exige confirmar con `CLONAR` o `clonar`.
- Usa `ddrescue` si esta disponible o `dd` como fallback.
- Al final pregunta si quieres cambiar UUIDs/GUIDs del clon.
- Regenera `fstab` con los UUIDs actuales.
- Regenera GRUB para que apunte al nuevo UUID de root.
- Puede instalar GRUB UEFI en modo removable para que el clon arranque en otro
  equipo sin depender de una entrada NVRAM existente.
- Pregunta si quieres expandir `/home` al espacio disponible.

Tambien puedes pasar los discos directo:

```bash
sudo bash scripts/clone-miniarch.sh /dev/sda /dev/sdb
```

Confundir origen y destino destruye datos. El destino se borra completo.

## Expandir `/home` Solamente

Si ya clonaste el disco y solo quieres expandir la particion 4:

```bash
sudo bash scripts/expand-home.sh /dev/sdb
```

Sin argumento, el script muestra el selector de discos:

```bash
sudo bash scripts/expand-home.sh
```

Si lo llamas desde un flujo que ya confirmo la operacion, puedes omitir la
confirmacion fuerte:

```bash
sudo bash scripts/expand-home.sh --yes /dev/sdb
```

MiniArch crea `/home` como particion 4 al final del disco. El script repara GPT
si el disco crecio despues de clonar, expande la particion 4 y ejecuta
`resize2fs`.

## Reparar `fstab` De Un Clon

Si cambiaste UUIDs/GUIDs y el clon cae en emergency mode porque `/`, `/home` o
swap no coinciden en `/etc/fstab`, arranca desde el ISO live y ejecuta:

```bash
sudo bash scripts/clone-miniarch.sh --repair-fstab /dev/sdb
```

El script monta el clon, escribe un `fstab` deterministico para la estructura de
MiniArch y agrega `/`, `/boot`, swap y `/home` usando los UUID actuales de las
particiones 1 a 4.

## Flujo Manual De Respaldo

Si necesitas hacerlo manualmente, identifica con cuidado origen y destino:

```bash
lsblk
```

Clona:

```bash
dd if=/dev/sda of=/dev/sdb bs=4M status=progress conv=fsync
sync
```

Repara GPT y expande `/home`:

```bash
sgdisk -e /dev/sdb
parted -s /dev/sdb resizepart 4 100%
partprobe /dev/sdb
e2fsck -f /dev/sdb4
resize2fs /dev/sdb4
```

Para NVMe, la particion sera algo como `/dev/nvme0n1p4`.

## Cambiar UUIDs Manualmente

Si vas a conectar el original y el clon al mismo tiempo, conviene cambiar IDs
del clon y regenerar `fstab`:

```bash
sgdisk -G /dev/sdb
e2fsck -f /dev/sdb2
tune2fs -U random /dev/sdb2
swaplabel -U "$(uuidgen)" /dev/sdb3
e2fsck -f /dev/sdb4
tune2fs -U random /dev/sdb4
```

Luego monta root, boot y home del clon y regenera `fstab` y GRUB. Sin regenerar
GRUB, `grub.cfg` conserva el UUID viejo de root y el clon no arranca:

```bash
mount /dev/sdb2 /mnt
mount /dev/sdb1 /mnt/boot
mount /dev/sdb4 /mnt/home
genfstab -U /mnt > /mnt/etc/fstab
arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg
umount -R /mnt
```

## Identidad del Clon

Un clon sale con el mismo hostname, `machine-id` y llaves de host SSH que el
original. Dos kioskos asi en la misma red chocan: mismo nombre `.local`, mismo
nombre del share y aviso de llave cambiada al entrar por SSH. El script pregunta
si quieres darle identidad propia (hostname nuevo, `machine-id` nuevo y llaves SSH
que se generan en el primer arranque). A mano, con el clon montado en `/mnt`:

```bash
echo minikiosk2 > /mnt/etc/hostname
uuidgen | tr -d '-' > /mnt/etc/machine-id
rm -f /mnt/etc/ssh/ssh_host_*
```

## Finalizar

Apaga el equipo:

```bash
poweroff
```

Retira el live ISO y arranca desde el disco clonado.
