#!/usr/bin/env bash
set -euo pipefail

install -d /etc/dnf/libdnf5.conf.d
printf '[main]\ninstall_weak_deps=False\n' > /etc/dnf/libdnf5.conf.d/10-microos.conf

own=(
  audioreach-topology/audioreach-topology
  gamescope/gamescope
  gamescope-session-y700/gamescope-session
  gamescope-session-y700/gamescope-session-steam
  hexagonrpc/hexagonrpc
  microset/microset
  microset/microset-settings
  microset/microset-fonts
  hyprland/hyprland
  hyprland/hyprutils
  hyprland/hyprlang
  hyprland/hyprgraphics
  hyprland/hyprwire
  hyprland/aquamarine
  hyprland/hyprcursor
  hyprland-guiutils/hyprtoolkit
  hyprland-guiutils/hyprland-guiutils
  hyprgrass/hyprgrass
  hyprsunset/hyprsunset
  hyprpicker/hyprpicker
  xdg-desktop-portal-hyprland/xdg-desktop-portal-hyprland
  matugen/matugen
  networkmanager/NetworkManager
  networkmanager/NetworkManager-libnm
  networkmanager/NetworkManager-wifi
  networkmanager/NetworkManager-tui
  networkmanager/NetworkManager-cloud-setup
  qt6-qtdeclarative/qt6-qtdeclarative
  microos-fonts/microos-fonts
  android-guest-apks/microos-android-guest-apks
  android-guest-systemui/microos-android-guest-systemui
  android-guestos/microos-android-guestos
  android-sensors/microos-android-sensors
  microos-android/microos-android
)

own_rpm() {
  local dir=/pkgs/${1%%/*} name=${1#*/} f found=()
  for f in "$dir"/*.rpm; do
    if [[ -f $f && $f != *.src.rpm && $(rpm -qp --qf '%{NAME}' "$f") == "$name" ]]; then
      found+=("$f")
    fi
  done
  (( ${#found[@]} == 1 )) || { echo "30-packages: expected one $name RPM in $dir, found ${#found[@]}" >&2; exit 1; }
  echo "${found[0]}"
}

rpms=()
for p in "${own[@]}"; do
  rpms+=("$(own_rpm "$p")")
done

qtd=$(own_rpm qt6-qtdeclarative/qt6-qtdeclarative)
qtdevr=$(rpm -qp --qf '%{VERSION}-%{RELEASE}' "$qtd")
[[ $qtdevr == *.microos ]] || { echo "30-packages: $qtd is $qtdevr, not a .microos build" >&2; exit 1; }
qtdevr=${qtdevr%.microos}
qtbase=$(rpm -qp --requires "$qtd" | sed -n 's/^qt6-qtbase(aarch-64) = //p')
[[ -n $qtbase && $qtbase != *$'\n'* ]] \
  || { echo "30-packages: $qtd requires no single qt6-qtbase(aarch-64) version: ${qtbase:-none}" >&2; exit 1; }
pair=$(/ctx/steps/qt-pair.sh "$qtdevr" "$qtbase")
mapfile -t qtopt <<<"$pair"
printf '30-packages: %s\n' "${qtopt[@]}" >&2

dnf -y "${qtopt[@]}" install \
  android-tools \
  btrfs-progs \
  dosfstools \
  jq \
  util-linux \
  rsync \
  dnsmasq \
  python3 \
  python3-gobject-base \
  chrony \
  wpa_supplicant \
  wireless-regdb \
  atheros-firmware \
  qcom-firmware \
  linux-firmware \
  mesa-dri-drivers \
  mesa-vulkan-drivers \
  mesa-libgbm \
  mesa-libEGL \
  mesa-libGL \
  vulkan-loader \
  vulkan-tools \
  sddm \
  sddm-wayland-generic \
  steam-devices \
  dbus-tools \
  gtk2 \
  gtk3 \
  openal-soft \
  pipewire \
  pipewire-pulseaudio \
  pipewire-alsa \
  pipewire-utils \
  wireplumber \
  alsa-ucm \
  libcamera \
  libcamera-ipa \
  libcamera-tools \
  libcamera-qcam \
  sdl2-compat \
  libXcomposite \
  libXdamage \
  libXfixes \
  libXi \
  libXinerama \
  libXrandr \
  libXrender \
  libXtst \
  libSM \
  libICE \
  at-spi2-atk \
  cups-libs \
  libssh2 \
  libva \
  libvdpau \
  google-noto-sans-cjk-vf-fonts \
  google-noto-color-emoji-fonts \
  google-noto-sans-arabic-vf-fonts \
  google-noto-sans-hebrew-vf-fonts \
  google-noto-sans-thai-vf-fonts \
  google-noto-sans-devanagari-vf-fonts \
  google-noto-sans-mono-vf-fonts \
  upower \
  procps-ng \
  bluez \
  e2fsprogs \
  quickshell \
  qt6-qtbase \
  qt6-qtwayland \
  qt6-qt5compat \
  qt6-qtsvg \
  qt6-qtimageformats \
  qt6-qtmultimedia \
  qt6-qtpositioning \
  qt6-qtshadertools \
  qt6-qtquicktimeline \
  qt6-qtsensors \
  qt6-qttools \
  qt6-qttranslations \
  qt6-qtvirtualkeyboard \
  kf6-kirigami \
  kf6-syntax-highlighting \
  kf6-kimageformats \
  kdialog \
  cava \
  cliphist \
  wl-clipboard \
  ydotool \
  wtype \
  brightnessctl \
  ddcutil \
  geoclue2 \
  grim \
  slurp \
  swappy \
  tesseract \
  tesseract-langpack-eng \
  fuzzel \
  ImageMagick \
  translate-shell \
  wlogout \
  qalculate \
  playerctl \
  pavucontrol-qt \
  plasma-nm \
  bluedevil \
  gnome-keyring \
  polkit-kde \
  dolphin \
  plasma-systemsettings \
  xdg-desktop-portal \
  xdg-desktop-portal-gtk \
  xdg-desktop-portal-kde \
  adw-gtk3-theme \
  breeze-icon-theme \
  breeze-cursor-theme \
  kvantum \
  qt6ct \
  python3-opencv \
  python3-pillow \
  python3-numpy \
  python3-cairo \
  python3-gobject \
  python3-dbus \
  python3-libsass \
  python3-pywayland \
  python3-psutil \
  gnome-desktop4 \
  glycin-thumbnailer \
  yq \
  ripgrep \
  kitty \
  firefox \
  loupe \
  fish \
  eza \
  ffmpeg-free \
  glib2 \
  bc \
  xdg-user-dirs \
  curl \
  wget2 \
  unzip \
  age \
  waydroid \
  "${rpms[@]}"

venv=/usr/lib/microos/ii-venv
wheels=/tmp/ii-wheels
pip=(/usr/share/python-wheels/pip-*-py3-none-any.whl)
[[ ${#pip[@]} == 1 && -f ${pip[0]} ]] || { echo "30-packages: expected one pip wheel, found ${pip[*]}" >&2; exit 1; }
mkdir -p "$wheels"
rpm2archive -n - < "$(own_rpm ii-wheels/microos-ii-wheels)" | tar -x -C "$wheels"
python3 -m venv --system-site-packages --without-pip "$venv"
PYTHONPATH=${pip[0]} "$venv/bin/python" -m pip install --no-index --no-deps --require-hashes --no-cache-dir --no-compile \
  --find-links "$wheels/usr/share/microos/ii-wheels" -r "$wheels/usr/share/microos/ii-wheels/ii-venv.txt"
"$venv/bin/python" -m compileall -q --invalidation-mode unchecked-hash "$venv/lib"
install -Dm644 -t /usr/share/licenses/microos-ii-venv "$wheels"/usr/share/licenses/microos-ii-wheels/*

rm /usr/share/applications/Waydroid.desktop /usr/share/applications/waydroid.market.desktop \
  /usr/share/applications/waydroid.app.install.desktop
install -d /usr/share/waydroid-extra
ln -s /var/lib/microos-android/images/current /usr/share/waydroid-extra/images
printf '%s\n' 'lxc.cgroup2.devices.allow = a' 'lxc.cgroup2.devices.deny = b *:* rwm' \
  'lxc.cgroup2.devices.deny = c 1:1 rwm' 'lxc.cgroup2.devices.deny = c 1:4 rwm' >> /usr/lib/waydroid/data/configs/config_base
python3 - /usr/lib/waydroid/tools/interfaces/IHardware.py <<'PY'
import sys

path = sys.argv[1]
reply = "        reader = req.init_reader()\n        local_response = response.new_reply()\n"
gate = ("        euid = req.sender_euid()\n"
        "        if euid not in (0, 1000) or code in (TRANSACTION_upgrade, TRANSACTION_upgrade2):\n"
        "            logging.warning(\"{}: refused call {} from uid {}\".format(SERVICE_NAME, code, euid))\n"
        "            return local_response, -1\n")
with open(path) as handle:
    text = handle.read()
if text.count(reply) != 1:
    sys.exit(f"{path}: the reply lines are not there once")
with open(path, "w") as handle:
    handle.write(text.replace(reply, reply + gate))
PY
rm /usr/lib/waydroid/tools/interfaces/__pycache__/IHardware.*.pyc

printf '[main]\nexcludepkgs=NetworkManager,NetworkManager-libnm,NetworkManager-wifi,NetworkManager-tui,NetworkManager-cloud-setup\n' \
  > /etc/dnf/libdnf5.conf.d/20-microos-networkmanager.conf
printf '[main]\nexcludepkgs=hyprland,hyprutils,hyprlang,hyprgraphics,hyprwire,hyprcursor,aquamarine,hyprgrass,hyprsunset,hyprpicker,xdg-desktop-portal-hyprland,hyprtoolkit,hyprland-guiutils,udis86,matugen,qt6-qtdeclarative\n' \
  > /etc/dnf/libdnf5.conf.d/20-microos-hyprland.conf
