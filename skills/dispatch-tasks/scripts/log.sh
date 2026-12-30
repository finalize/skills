#!/usr/bin/env bash
# 司令塔の記録に1行足す。時刻は時計から入れる（手で書くと、覚えで書いた時刻が混じる）。
# 使い方: log.sh -T <司令塔のフォルダ> <本文>
set -euo pipefail

tower=""
while getopts "T:" opt; do
  case $opt in
    T) tower=$OPTARG ;;
    *) exit 2 ;;
  esac
done
shift $((OPTIND - 1))
if [ -z "$tower" ] || [ -z "$*" ]; then
  sed -n '3p' "$0" >&2
  exit 2
fi
[ -d "$tower" ] || { echo "司令塔のフォルダが無い: $tower" >&2; exit 1; }
text=$*
echo "- $(date '+%Y-%m-%d %H:%M') ${text//$'\n'/ }" >>"$tower/log.md"
