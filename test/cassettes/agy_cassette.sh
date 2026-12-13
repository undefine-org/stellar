#!/usr/bin/env bash
# Offline Antigravity CLI (agy 1.5.18) PTY cassette player.
# Replays real recorded screen frames deterministically with ZERO LLM / network calls,
# while maintaining a persistent background child process (like real agy's MCP / language server).
set -u

# Simulate persistent MCP / language-server child process (:has-kids? true)
sleep 60 &
BG_CHILD=$!
trap 'kill "$BG_CHILD" 2>/dev/null || true' EXIT INT TERM

RULE="────────────────────────────────────────────────────────────────────────"

render_idle() {
  printf '\033[2J\033[H'
  printf '  Antigravity CLI 1.5.18\n'
  printf '  work-project (Gemini 4 Neon · medium)\n\n'
  printf '%s\n' "$RULE"
  printf '> \n'
  printf '%s\n' "$RULE"
  printf '? for shortcuts                     work-project (Gemini 4 Neon · medium)  /agents'
}

render_working() {
  printf '\033[2J\033[H'
  printf '> Fix the agent running vs idle indicator\n'
  printf '○ Thought for 12.4s (Inspecting pane state transitions...)\n'
  printf '● Used 3 tools (McpWorkProjectReadFile ×3)\n'
  printf '⣟  Working...\n'
  printf '%s\n' "$RULE"
  printf '> \n'
  printf '%s\n' "$RULE"
  printf 'esc to cancel                       work-project (Gemini 4 Neon · medium)  /agents'
}

render_blocked() {
  printf '\033[2J\033[H'
  printf 'Do you want to proceed?\n'
  printf '  [1] Allow once   [2] Allow always   [3] No, and tell\n'
  printf '%s\n' "$RULE"
  printf '> \n'
  printf '%s\n' "$RULE"
  printf 'Waiting for input                   work-project (Gemini 4 Neon · medium)  /agents'
}

render_done() {
  printf '\033[2J\033[H'
  printf 'Done! Fixed the streaming state machine and thinking indicator.\n'
  printf '%s\n' "$RULE"
  printf '> \n'
  printf '%s\n' "$RULE"
  printf '? for shortcuts                     work-project (Gemini 4 Neon · medium)  /agents'
}

render_typing() {
  printf '\033[2J\033[H'
  printf 'Done! Fixed the streaming state machine and thinking indicator.\n'
  printf '%s\n' "$RULE"
  printf '> next task\n'
  printf '%s\n' "$RULE"
  printf '? for shortcuts                     work-project (Gemini 4 Neon · medium)  /agents'
}

printf '\033[?1049h'
render_idle

while IFS= read -r cmd; do
  case "$cmd" in
    idle)    render_idle ;;
    start)   render_working ;;
    block)   render_blocked ;;
    done)    render_done ;;
    type)    render_typing ;;
    quit)    break ;;
  esac
done

printf '\033[?1049l'
