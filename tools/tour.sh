#!/usr/bin/env bash
# Invoked by the Stellar wrapper with a pinned launcher and read-only examples.
set -euo pipefail
bin=$1
book=$2
template=$3
choice=${4:-}
case "$choice" in ""|room|groups) ;; *) echo "Use stellar tour [room|groups]" >&2; exit 2;; esac
home=$(mktemp -d /tmp/stellar-tour.XXXXXXXX)
pid=
cleanup() {
  if [[ -n $pid ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf -- "$home"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
cd "$home"
cp "$book" init.ec.org
agenda=$home/meeting.ec.org
cat "$template" > "$agenda"
stellar() {
  env -i HOME="$home" USER=reader XDG_RUNTIME_DIR="$home" SHELL="$BASH" PATH="$PATH" \
    STELLAR_INIT="$home/init.ec.org" STELLAR_SOCKET="$home/desk.sock" LOOM_MUX_WEB_PORT=0 \
    "$bin" "$@"
}
echo "Saturday workshop"
echo "Thirty people signed up. The room has 24 seats. Can everyone take part?"
echo
env -i HOME="$home" USER=reader XDG_RUNTIME_DIR="$home" SHELL="$BASH" PATH="$PATH" \
  STELLAR_INIT="$home/init.ec.org" STELLAR_SOCKET="$home/desk.sock" LOOM_MUX_WEB_PORT=0 \
  "$bin" daemon > log 2>&1 &
pid=$!
for ((i=0;i<200;i++)); do
  [[ -S desk.sock ]] && break
  sleep .1
done
if [[ ! -S desk.sock ]]; then cat log >&2; exit 1; fi
check_plan() {
  local reply run folder i
  reply=$(stellar jobs run seating)
  if [[ $reply =~ \"run\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
    run=${BASH_REMATCH[1]}
  else
    echo "$reply" >&2
    exit 1
  fi
  folder=$home/.local/state/stellar/runs/$run
  for ((i=0;i<250;i++)); do
    if [[ -f $folder/facts.jsonl ]]; then
      case "$(cat "$folder/facts.jsonl")" in
        *'"REVIEW"'*) report=$folder/report.ec.org; cat "$report"; return;;
        *'"FAILED"'*) break;;
      esac
    fi
    sleep .1
  done
  stellar jobs runs >&2
  exit 1
}
echo "Stellar is checking the first plan. This takes a few seconds."
check_plan
first=$report
original=$(cat "$first")
echo
echo "You decide. Use a larger room with 36 seats, or run two equal groups?"
if [[ -z $choice && -t 0 ]]; then
  read -r -p "Choose [1] larger room or [2] two groups (default 1)  " answer || answer=
  case $answer in 2|groups) choice=groups;; 1|room|"") choice=room;; *) echo "No change made."; exit 1;; esac
fi
if [[ $choice == groups ]]; then
  old=':GROUPS: 1'; new=':GROUPS: 2'
else
  old=':SEATS: 24'; new=':SEATS: 36'
fi
echo "Changing just one line in meeting.ec.org"
echo "  - $old"
echo "  + $new"
plan=$(cat "$agenda")
printf '%s\n' "${plan/"$old"/"$new"}" > next
mv next "$agenda"
echo
echo "Stellar is checking your revision."
check_plan
[[ $report != "$first" && $(cat "$first") == "$original" ]]
echo
echo "Both reports are available for review. The first still says"
echo "$original"
echo "Nothing was booked or sent. Closing this temporary workspace."
stellar shutdown >/dev/null
wait "$pid"
pid=
