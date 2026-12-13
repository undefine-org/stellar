#!/usr/bin/env bash
set -euo pipefail
for route in room groups; do
  output=$("$1" tour "$route")
  printf '%s\n' "$output"
  [[ $(grep -c 'Short by 6.' <<< "$output") == 2 ]]
  case $route in
    room) grep -Fq '36 seats available. Everyone fits with 6 to spare.' <<< "$output";;
    groups) grep -Fq '24 seats available. Everyone fits with 9 to spare.' <<< "$output";;
  esac
done
