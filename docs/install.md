# Installing Dodotux Nest

Dodotux Nest is Debian testing (Forky) with the Dodotux desktop and the Dodotux package archive. You
install plain Debian with Debian's own installer, then turn it into Dodotux Nest with one command.

This guide is for people who have installed Debian before: its text-mode choices, manual
partitioning and the command line. There is no live image with a graphical installer yet; it is
planned, and until then Dodotux Nest is not meant for someone installing Linux for the first time.

> Dodotux Nest follows Debian testing, and testing does not get security updates in a timely manner.

## 1. Debian

Take the weekly netinst image of Debian testing for amd64 and check it:

```sh
base=https://cdimage.debian.org/cdimage/weekly-builds/amd64/iso-cd
wget "$base/debian-testing-amd64-netinst.iso" "$base/SHA512SUMS" "$base/SHA512SUMS.sign"
# Debian Testing CDs Automatic Signing Key, as listed on https://www.debian.org/CD/verify
gpg --keyserver keyring.debian.org --recv-keys F41D30342F3546695F65C66942468F4009EA8AC3
gpg --verify SHA512SUMS.sign SHA512SUMS
sha512sum --ignore-missing -c SHA512SUMS
```

Install it as usual, with these choices:

- **Partitioning:** manual, as you like. Dodotux Nest needs nothing special; snapshots before every
  `apt` (section 3) need `/` on Btrfs. If another disk holds another system, its EFI system
  partition shows up in the list too: set it to "do not use the partition", so that only the EFI
  partition of the disk you install to remains. GRUB goes to the EFI partition the installer
  mounts, and it also writes the removable media path `EFI/BOOT` there on every GRUB upgrade:
  on another system's partition that would replace its boot loader.
- **Root password:** leave it empty. Your user then gets `sudo`.
- **Software selection:** untick "Debian desktop environment" and every desktop below it; keep
  "standard system utilities". Tick "SSH server" if you want to paste the command of section 2 from
  another computer: the text console has no clipboard.
- **Boot loader:** GRUB, on the EFI system partition of the disk you install to. The installer
  finds other systems on other disks and adds them to the GRUB menu by itself.

## 2. Dodotux Nest, one command

Log in as your user, on the text console or over SSH, and run:

```sh
wget -O /tmp/dodotux-archive-keyring.deb https://apt.dodotux.org/pool/main/d/dodotux-archive-keyring/dodotux-archive-keyring_0.2.0_all.deb && echo "83ccbc128e6779a146e7ae784eabccbac82761bbb41f3ecefafb17c39f8edc86  /tmp/dodotux-archive-keyring.deb" | sha256sum -c && sudo apt install /tmp/dodotux-archive-keyring.deb && sudo apt update && sudo apt install dodotux-nest
```

It downloads the package with the key of the Dodotux archive, refuses it unless its checksum is the
one above, installs it (the key, the APT source and a pin that keeps our builds ahead of Debian's),
then installs `dodotux-nest`. Reboot: greetd asks for your name and password and starts Dodotux.

With more than one monitor, name the main one, where the pointer starts and where the desktop icons
and the password field of the lock screen go, in `/etc/dodo/session.conf` (`wlr-randr` lists the
names):

```sh
echo 'primary = DP-1' | sudo tee -a /etc/dodo/session.conf
```

If the main monitor is unplugged and plugged back in, its desktop icons stay on the other monitor
for now.

`dodotux-nest` brings the Dodotux desktop, the login screen (greetd with tuigreet in the Chamarel
colours, set in `/etc/greetd/dodotux.toml`; its look in `/etc/greetd/dodotux-tuigreet.toml`), compressed swap in memory (zram, half of the RAM) and Dodotux Nest's
name in `/etc/os-release`. GRUB keeps Debian's name, so the boot loader stays in `EFI/debian` and the
boot menu says Debian GNU/Linux. It never touches disks or swap partitions.

## 3. After the install

Each of these is optional.

**zsh as your shell.** Dodotux sets zsh up (its shared settings, the starship prompt, suggestions as
you type): at the first login to Dodo a `~/.zshrc` that reads them is put in a home that has no zsh
files. The login shell stays bash until you change it:

```sh
chsh -s /usr/bin/zsh
```

It takes effect at the next login.

**Snapshots before every `apt`** (`/` on Btrfs):

```sh
sudo apt install snapper
sudo snapper -c root create-config /
```

`snapper` then takes a pair of snapshots around every `apt` run and one at every boot
(`sudo snapper list`). The installer puts `/` in the Btrfs subvolume `@rootfs`; the snapshots are in
`/.snapshots` inside it.

To go back to a snapshot, for example after an `apt` run that went wrong, put the snapshot in place
of `@rootfs` and reboot (here snapshot 6; `/dev/sdX3` is the Btrfs partition, `findmnt /` shows it):

```sh
sudo mount -o subvolid=5 /dev/sdX3 /mnt
sudo mv /mnt/@rootfs /mnt/@rootfs.old
sudo btrfs subvolume snapshot /mnt/@rootfs.old/.snapshots/6/snapshot /mnt/@rootfs
sudo rmdir /mnt/@rootfs/.snapshots
sudo mv /mnt/@rootfs.old/.snapshots /mnt/@rootfs/.snapshots
sudo umount /mnt
sudo reboot
```

When the system works again, delete the old one: mount as above, then
`sudo btrfs subvolume delete /mnt/@rootfs.old`. If the system does not boot at all, run the same
commands from the rescue mode of the installer image. Everything in `@rootfs` goes back, `/var/log`
included; `/home` and other partitions do not. Never go back while a hibernation image is waiting
on the swap partition.

An `apt` run that was cut off (a power cut) usually needs no snapshot:
`sudo dpkg --configure -a`, then `sudo apt install -f`.

**Firmware for AMD graphics.** The installer adds it when it sees the card; if it did not:

```sh
sudo apt install firmware-amd-graphics
```

**Hibernation** needs a swap partition at least as large as the RAM and Secure Boot off (the kernel
refuses hibernation under Secure Boot). The installer already points the system at the swap
partition for resuming (`/etc/initramfs-tools/conf.d/resume`). zswap is turned off, as zram already
compresses swap:

```sh
echo 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT zswap.enabled=0"' | sudo tee /etc/default/grub.d/zswap.cfg
sudo update-grub
```

**Another system in the boot menu.** The installer adds other systems it finds by itself. If one
is missing (a disk that was unplugged at install time), plug it in and run `sudo update-grub`.

## Atoll on its own

[Atoll](https://github.com/dodotux/atoll), the compositor of Dodotux, also runs without the rest of
the desktop. On Debian forky, amd64 or arm64, run the command of section 2 with `dodo-atoll` at its
end in place of `dodotux-nest`. Then choose Atoll on your login screen, or run `atoll` on the text
console if you have none. It starts with an empty background: right-click it for the menu. A panel
and a terminal are yours to add, for example `sudo apt install foot`. New versions come with
`apt upgrade`.

The archive also holds our builds of some Debian packages, such as labwc, xfce4-panel and
xfdesktop4. If you have those installed, the next `apt upgrade` replaces them with ours.

## Banyan beside your file manager

[Banyan](https://github.com/dodotux/banyan) is the file manager of Dodotux. It is young: it looks
through folders, shows previews (PDF documents too) and opens files, and does not copy, move, rename or
delete them yet. So the desktop does not bring it, and it leaves the file manager you have the default.
To try it on Dodotux:

```sh
sudo apt update && sudo apt install dodo-banyan
```

It is then in the menu as Banyan. It runs on another desktop too: on Debian forky, amd64 or arm64, run
the command of section 2 with `dodo-banyan` at its end in place of `dodotux-nest`; what is said above
of our builds of Debian packages holds there as well.

Most MP4 films play in its previews, and have thumbnails, only with `gstreamer1.0-libav`. Dodotux
recommends that package; on another desktop install it with `sudo apt install gstreamer1.0-libav`.

`sudo apt purge dodo-banyan` takes it away, and `sudo apt autoremove` what came with it and nothing else
needs. On another desktop our archive stays set up, and `apt upgrade` goes on taking our builds from it.
To end that too, put Debian's versions back as the next section says, then run
`sudo apt purge dodotux-archive-keyring`.

## Removing Dodotux Nest

`sudo apt remove dodotux-nest` gives `/etc/os-release` and dpkg's vendor back to Debian. To go
further:

```sh
sudo apt purge dodotux-nest dodotux greetd tuigreet systemd-zram-generator
sudo apt autoremove --purge
```

A few Debian packages come from our archive as rebuilds with our patches: their versions end in
`+dodobian<N>` or `+dodotux<N>` (labwc, libxfce4ui-2-0 and the rest of libxfce4ui, libxfce4windowing-0-0,
xfce4-panel with libxfce4panel-2.0-4, xfce4-whiskermenu-plugin, xfdesktop4). Remove them, or put
Debian's versions back, **before** you remove `dodotux-archive-keyring`: without the archive
nothing updates them. First list the ones still installed:

```sh
dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' | awk '$1 == "ii" && $3 ~ /\+dodo(bian|tux)/ { print $2 }'
```

Then ask apt for Debian's version of each package listed, with `/forky` after its name, for example:

```sh
sudo apt install --allow-downgrades libxfce4ui-2-0/forky libxfce4ui-common/forky
```

apt shows what it will downgrade or remove and asks before it does anything. If it says a package
has no version in forky, Debian no longer ships it: remove that one with `sudo apt purge <name>`.
