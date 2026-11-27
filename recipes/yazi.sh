#!/usr/bin/env bash
# yazi: async terminal file manager.
# https://github.com/sxyazi/yazi  (plugins: https://github.com/AnirudhG07/awesome-yazi,
# flavors: https://github.com/yazi-rs/flavors)
#
# Plugin shortlist (ya pack -a <name>, then wire up in yazi.toml / keymap.toml /
# init.lua per each plugin's README):
#   wylie102/duckdb            csv/tsv/json/parquet/xlsx/db previews; H/L scroll columns, g o / g u open
#   yazi-rs/plugins:mime-ext   fast mime by extension ([[plugin.prepend_fetchers]] prio = "high")
#   yazi-rs/plugins:smart-paste   p pastes into hovered dir
#   yazi-rs/plugins:smart-enter   l enters dir or opens file (open_multi = true)
#   yazi-rs/plugins:smart-filter  F
#   yazi-rs/plugins:full-border   rounded borders
#   yazi-rs/plugins:piper      previews from any command (tar tf, bat, glow, eza -T, hexyl fallback)
#   yazi-rs/plugins:vcs-files  g c: changed files
#   yazi-rs/plugins:mount      M: mount/unmount/eject
#   GianniBYoung/rsync         R: copy with rsync
#   Sonico98/exifaudio, gesellkammer/audio-preview   audio metadata previews
#   pirafrank/what-size        . s: size of selection
#   llanosrocas/yaziline       status line
#   lpnh/fr                    f r / f a: content search with rg / rga
#   Rolv-Apneseth/bypass       skip single-child dirs on l / h
#   Rolv-Apneseth/starship.yazi, mikavilpas/easyjump.yazi, orhnk/system-clipboard.yazi,
#   josephschmitt/auto-layout.yazi, boydaihungst/thunar-bulk-rename.yazi, BBOOXX/file-actions.yazi

install() {
  cargo install --locked yazi-fm yazi-cli
}
