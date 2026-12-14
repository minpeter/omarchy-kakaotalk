# Maintainer: minpeter <https://github.com/minpeter/omarchy-kakaotalk>
# Unofficial Linux configuration scripts & Soda 11 prefix wrapper for KakaoTalk.
# Does NOT redistribute KakaoTalk binaries, icons, or proprietary fonts.

pkgname=omarchy-kakaotalk
pkgver=0.2.0
pkgrel=1
pkgdesc="Unofficial Linux host integration and standalone Soda 11 Wine wrapper for KakaoTalk (Omarchy, Hyprland, Niri, Arch)"
arch=('any')
url="https://github.com/minpeter/omarchy-kakaotalk"
license=('MIT')
options=('!debug')
depends=(
  'bash'
  'curl'
  'python'
  'tar'
  'xz'
  'wl-clipboard'
  'imagemagick'
  'icoextract'
  'noto-fonts-cjk'
  'noto-fonts-emoji'
  'lib32-mesa'
  'lib32-gnutls'
  'lib32-libpulse'
  'lib32-alsa-lib'
  'lib32-fontconfig'
  'lib32-libglvnd'
)
optdepends=(
  'fcitx5-hangul: Korean Hangul input via Fcitx5 XIM'
  'xwayland-satellite: XWayland support for Wine under Niri'
  'xclip: X11 clipboard fallback for image pasting'
  'bottles: optional legacy Bottles prefix backend'
)
install=omarchy-kakaotalk.install
source=()
sha256sums=()

package() {
  local src="$startdir"

  install -Dm755 "$src/bin/omarchy-kakaotalk" "$pkgdir/usr/bin/omarchy-kakaotalk"
  install -Dm755 "$src/bin/omarchy-kakaotalk-clip-bridge" "$pkgdir/usr/bin/omarchy-kakaotalk-clip-bridge"
  install -Dm755 "$src/install.sh" "$pkgdir/usr/bin/omarchy-kakaotalk-install"
  install -Dm755 "$src/setup-bottle.sh" "$pkgdir/usr/bin/omarchy-kakaotalk-setup"
  install -Dm755 "$src/doctor.sh" "$pkgdir/usr/bin/omarchy-kakaotalk-doctor"

  install -Dm644 "$src/hypr/kakaotalk.lua" "$pkgdir/usr/share/$pkgname/hypr/kakaotalk.lua"
  install -Dm644 "$src/hypr/kakaotalk.conf" "$pkgdir/usr/share/$pkgname/hypr/kakaotalk.conf"
  install -Dm644 "$src/niri/kakaotalk.kdl" "$pkgdir/usr/share/$pkgname/niri/kakaotalk.kdl"
  install -Dm644 "$src/fcitx5/conf/xim.conf" "$pkgdir/usr/share/$pkgname/fcitx5/conf/xim.conf"

  install -Dm644 "$src/LICENSE" "$pkgdir/usr/share/licenses/$pkgname/LICENSE"
  install -Dm644 "$src/README.md" "$pkgdir/usr/share/doc/$pkgname/README.md"
}
