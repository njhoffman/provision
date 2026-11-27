#!/usr/bin/env bash
# deadd-notification-center: notification daemon with a slide-out center, plus
# notify-send.py for its extended hints.
# https://github.com/phuhl/linux_notification_center
#
#   notify-send.py "Icons are" "COOL" --hint string:image-path:face-cool
#   notify-send.py "Buttons" "Like them?" --hint boolean:action-icons:true --action yes:face-cool no:face-sick
#   notify-send.py "Progress" "33%" --hint int:has-percentage:33
#   notify-send.py "Brightness" "$b/100" --hint string:image-path:video-display boolean:transient:true \
#     int:has-percentage:"$b" --replaces-process brightness-popup

install() {
  uv tool install notify-send-py
  local tag base lang
  tag=$(curl -fsSL https://api.github.com/repos/phuhl/linux_notification_center/releases/latest | jq -r .tag_name)
  base=https://raw.githubusercontent.com/phuhl/linux_notification_center/$tag/translation
  mkdir -p ~/.local/bin
  # Download beside it and rename: overwriting a running binary fails.
  curl -fL -o ~/.local/bin/deadd-notification-center.new \
    "https://github.com/phuhl/linux_notification_center/releases/download/$tag/deadd-notification-center"
  chmod +x ~/.local/bin/deadd-notification-center.new
  mv -f ~/.local/bin/deadd-notification-center.new ~/.local/bin/deadd-notification-center
  # The release binary looks for its translations in ../share/locale beside
  # itself and exits when not even English is there ("Could not find English
  # locale"); the release ships the binary alone.
  for lang in bn_BD de en ru tr; do
    curl -fL --create-dirs -o ~/.local/share/locale/$lang/LC_MESSAGES/deadd-notification-center.mo \
      "$base/$lang/LC_MESSAGES/deadd-notification-center.mo"
  done
}

# User unit from systemd/, running the copy installed above. Copied,
# not linked: `systemctl --user disable` (notify-daemon switching to another
# daemon) deletes a linked unit file, which would leave a system-wide unit
# running /usr/bin/deadd-notification-center in its place. A different unit
# file already there is kept as .bak.
configure() {
  local src=${PROVISION_ROOT:-$HOME/git/provision}/systemd/deadd-notification-center.service
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/deadd-notification-center.service
  mkdir -p "${dest%/*}"
  if [[ -L $dest ]]; then
    rm "$dest"
  elif [[ -e $dest ]] && ! cmp -s "$src" "$dest"; then
    mv "$dest" "$dest.bak"
  fi
  command install -m 644 "$src" "$dest"
  systemctl --user daemon-reload
}
