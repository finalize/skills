#!/usr/bin/env bash
# この Mac に、重い処理をする子をもう1人足す余裕があるかを、1行で出す。待たせも止めもしない。決めるのは司令塔。
# 使い方: room.sh
#   値が読めなければ「余裕は分からない」と出して 1 で終わる。上限の決め方は references/measured.md
set -euo pipefail
export LC_ALL=C PATH="$PATH:/usr/sbin"

mac=$(sysctl -n vm.loadavg hw.ncpu hw.memsize vm.compressor_bytes_used kern.memorystatus_vm_pressure_level 2>/dev/null | tr -d '{}' | tr '\n' ' ') || mac=""
disk=$(df -g / 2>/dev/null | awk 'END { print $4 }') || disk=""

awk -v values="$mac $disk" 'BEGIN {
  n = split(values, v, " ")
  for (i = 1; i <= n; i++) if (v[i] !~ /^[0-9]+(\.[0-9]+)?$/) n = 0
  if (n != 8) { print "余裕は分からない（sysctl か df が読めない）"; exit 1 }
  gb = 1024 * 1024 * 1024
  load = sprintf("%.0f", v[2]) + 0; load_max = v[4] * 10
  compressed = sprintf("%.1f", v[6] / gb) + 0; compressed_max = v[5] / gb / 4
  pressure_is_normal = v[7] == 1
  disk_free = v[8] + 0; disk_min = 10
  if (load > load_max) short = short "・負荷"
  if (compressed > compressed_max || !pressure_is_normal) short = short "・メモリ"
  if (disk_free < disk_min) short = short "・ディスク"
  verdict = short == "" ? "余裕あり" : "余裕なし（" substr(short, length("・") + 1) "）"
  printf "%s | 負荷 %d（上限 %d）| メモリの圧縮 %.1fGB（上限 %.1f）、OS の知らせ %s | ディスクの空き %dGB（下限 %d）\n",
    verdict, load, load_max, compressed, compressed_max, (pressure_is_normal ? "なし" : "不足"), disk_free, disk_min
}'
