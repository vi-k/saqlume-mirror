#!/usr/bin/env bash
# Версии Claude Code и Codex на диске: что стоит, что вышло, кто держит старые.
#   agent-versions.sh           в терминале — отчёт и вопросы «обновить? удалить?»
#   agent-versions.sh --report  только отчёт; без терминала (из Claude) — так же
#   agent-versions.sh --yes     все предложения принять без вопросов
#   agent-versions.sh --summary свободные старые версии строками
#                               «claude|codex-server <версия> <КБ>», без сети
#   --pause                     в конце ждать любую клавишу (терминал окна)
#   --lang=ru|en                язык; без него — первый язык macOS, потом LANG
#   цвета — только в терминале; NO_COLOR=1 выключает, FORCE_COLOR=1 включает
#
# Едет в бандле Saqlume (Contents/Resources/agent-versions.sh): «Инструменты →
# Версии Claude и Codex…» запускает его в терминале окна, вкладка «Здоровье»
# зовёт с --summary.
#
# Claude Code: каждая версия — бинарь ~/.local/share/claude/versions/<версия>,
# активная — цель симлинка ~/.local/bin/claude. С 2.1.349 версия — ссылка
# на бинарь в бандле versions/bundles/<версия>@<хэш>/claude.app: держат
# и удаляют тогда бандл, а каталог bundles сам версией не считается. Держит версию сессия,
# запущенная до обновления; имя, каталог и статус сессии — в
# ~/.claude/sessions/<pid>.json. Сессию, переведённую в фон, держит её
# прежний терминал: его json хранит parkedJobId, статус в нём застыл в миг
# перевода, а сама сессия живёт в задаче ~/.claude/jobs/<id> под другим PID.
# Codex: окно — npm-пакет @openai/codex, обновляется только руками. Сервер
# (app-server-daemon) обновляется сам и копит каталоги в releases/,
# активный — цель симлинка current.
# Удаляется только то, что не активно и не занято ни одним процессом; перед
# каждым rm занятость проверяется заново.

set -u

CLAUDE_LINK=~/.local/bin/claude
CLAUDE_DIR=~/.local/share/claude/versions
SESSIONS_DIR=~/.claude/sessions
JOBS_DIR=~/.claude/jobs
DAEMON_DIR=~/.codex/packages/app-server-daemon

mode=
pause=0
lang=
for arg in "$@"; do
  case "$arg" in
    --report) mode=report ;;
    --yes) mode=yes ;;
    --summary) mode=summary ;;
    --pause) pause=1 ;;
    --lang=*) lang=${arg#--lang=} ;;
    *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
done
if [ -z "$mode" ]; then
  mode=ask
  [ -t 0 ] && [ -t 1 ] || mode=report
fi

# Язык отчёта: окно Saqlume передаёт свой, иначе — первый язык macOS (у
# владельца LANG=en_US при русской системе), иначе LANG. Русский или
# английский (бэклог: «Скрипт версий Claude и Codex говорит только
# по-русски»).
if [ -z "$lang" ]; then
  lang=$(defaults read -g AppleLanguages 2>/dev/null |
    sed -n '2s/[^a-zA-Z]*\([a-zA-Z]*\).*/\1/p')
fi
case "${lang:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}" in
  ru*) lang=ru ;;
  *) lang=en ;;
esac
t() { # t "по-русски" "in English"
  if [ "$lang" = ru ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

# Сводка — только последние строки: отчёт идёт в никуда, сводка в fd 3.
if [ $mode = summary ]; then
  exec 3>&1 >/dev/null
fi

latest() { # latest пакет — dist-tags.latest из npm; сводка в сеть не ходит
  [ $mode = summary ] || npm view "$1" dist-tags.latest 2>/dev/null
}

# Цвет: строка версии целиком зелёная, если версия активна, жёлтая — если
# старую держат, голубая — если её можно убрать; номер версии жирный. Синий —
# строки-заголовки, жирное в них — название; красный — сломано, белый —
# команды для копирования, светлый жирный — имена сессий. Остальной текст
# серый: N сбрасывает цвет обратно в серый, b снимает только жирность, OFF —
# в цвет терминала, для чужого вывода (claude update, npm) и на выходе.
if { [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; } || [ -n "${FORCE_COLOR:-}" ]; then
  B=$'\e[1m' b=$'\e[22m' H=$'\e[34m' L=$'\e[1;38;5;253m' W=$'\e[97m' R=$'\e[31m' G=$'\e[32m' Y=$'\e[33m' M=$'\e[35m' C=$'\e[36m'
  OFF=$'\e[0m' N=$'\e[0;38;5;244m'
  printf '%s' "$N"
  trap 'printf "%s" "$OFF"' EXIT
else
  B= b= H= L= W= R= G= Y= M= C= N= OFF=
fi

newer() { # newer A B — истина, если A строго новее B
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

size() { du -sh "$1" 2>/dev/null | cut -f1; }

offer() { # offer "что сделать" команда... — спросить и выполнить
  local what=$1; shift
  local shown="$*"
  shown=${shown/#remove /rm -rf }
  case $mode in
    report|summary) printf '  %s→ %s:%s  %s\n' "$C" "$what" "$N" "$W${shown//$HOME/~}$N"; return 1 ;;
    yes) printf '  %s→ %s%s\n' "$C" "$what" "$N" ;;
    ask)
      local a
      read -r -p "  ${C}→ $what?${N} [y/N] " a </dev/tty
      [[ $a == [yYдД]* ]] || return 1 ;;
  esac
  printf '%s' "$OFF"
  "$@"
  local rc=$?
  printf '%s' "$N"
  return $rc
}

# PID сессии Claude, из которой запущен скрипт (через `!` или Bash-инструмент).
self_claude=
p=$$
while [ "${p:-0}" -gt 1 ]; do
  if [ -f "$SESSIONS_DIR/$p.json" ]; then self_claude=$p; break; fi
  p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
done

parked() { # parked задача — где теперь живёт сессия, переведённая в фон
  local job=$1 f p v live=
  for f in $(grep -lF "\"$job" "$SESSIONS_DIR"/*.json 2>/dev/null); do
    read -r p v < <(jq -r --arg j "$job" \
      'select(.jobId == $j) | "\(.pid) \(.version // "?")"' "$f" 2>/dev/null)
    if [ -n "${p:-}" ] && kill -0 "$p" 2>/dev/null; then live="PID $p, $B$v$b"; break; fi
  done
  if [ -z "$live" ] && [ -f "$JOBS_DIR/$job/state.json" ]; then
    live=$(jq -r --arg none "$(t 'процесса нет' 'no process')" \
      '"\($none), \(.state // "?"), \(.cliVersion // "?")"' "$JOBS_DIR/$job/state.json")
  fi
  echo "${live:-$(t 'задачи больше нет' 'the job is gone')}"
}

ago() { # ago мс — сколько прошло с метки времени в миллисекундах
  local s=$(( $(date +%s) - $1 / 1000 ))
  if [ $s -lt 60 ]; then echo "<1 $(t мин min)"
  elif [ $s -lt 3600 ]; then echo "$((s / 60)) $(t мин min)"
  elif [ $s -lt 86400 ]; then echo "$((s / 3600)) $(t ч h)"
  else echo "$((s / 86400)) $(t дн d)"; fi
}

short() { # short PID — командная строка без пути к программе и с ~ вместо $HOME
  ps -o command= -p "$1" 2>/dev/null | sed -E "s|^[^ ]*/([^/ ]+)|\1|; s|$HOME|~|g" | cut -c1-90
}

running() { # running PID — команды, которые сессия Claude выполняет сейчас
  local c
  for c in $(pgrep -P "$1"); do
    ps -o command= -p "$c" 2>/dev/null | grep -F 'shell-snapshots/snapshot-' |
      sed "s/.*eval '//; s/' < \/dev\/null.*//; s/^cd [^ ]* && //; s|$HOME|~|g" | cut -c1-90
  done
}

pty_session() { # pty_session PID — сессия Claude в этом PTY-хосте, если она есть
  local c
  case $(ps -o command= -p "$1" 2>/dev/null) in *--bg-pty-host*) ;; *) return 1 ;; esac
  for c in $(pgrep -P "$1"); do
    [ -f "$SESSIONS_DIR/$c.json" ] && { echo "$c"; return; }
  done
  return 1
}

pty_host() { # pty_host PID — чей это терминал, если процесс — PTY-хост фоновой сессии
  local cmd c
  cmd=$(ps -o command= -p "$1" 2>/dev/null)
  case $cmd in *--bg-pty-host*) ;; *) return 1 ;; esac
  case $cmd in *--bg-spare*) t 'запасной терминал для новых фоновых сессий' 'spare terminal for new background sessions'; echo; return ;; esac
  if c=$(pty_session "$1"); then echo "$(t 'терминал фоновой сессии' 'terminal of the background session') PID $c"; return; fi
  t 'терминал фоновой сессии, самой сессии в нём уже нет' 'terminal of a background session that has left it'; echo
}

describe_all() { # describe_all PID... — держатели, кроме PTY-хоста, чья сессия уже в списке
  local pid c
  for pid in "$@"; do
    c=$(pty_session "$pid") && printf '%s\n' "$@" | grep -qx "$c" && continue
    describe "$pid"
  done
}

# Статус в json — снимок: idle пишется в конце каждого хода, и сессия, которой
# ответят через минуту, тоже idle. Поэтому рядом со статусом — сколько он
# держится, а под ним — команды, которые у сессии идут прямо сейчас.
describe() { # строка о процессе: сессия Claude по её json или командная строка
  local pid=$1 started json name cwd status since job tty cmd mark=
  started=$(ps -o lstart= -p "$pid" 2>/dev/null | awk '{print $3, $2, substr($4, 1, 5)}')
  [ "$pid" = "$self_claude" ] && mark="  ${M}← $(t 'эта сессия' 'this session')${N}"
  json=$SESSIONS_DIR/$pid.json
  if [ -f "$json" ]; then
    name=$(jq -r --arg none "$(t 'без имени' 'unnamed')" '.name // $none' "$json")
    cwd=$(jq -r '.cwd // "?"' "$json" | sed "s|^$HOME|~|")
    job=$(jq -r '.parkedJobId // empty' "$json")
    if [ -n "$job" ]; then
      status=$(t 'переведена в фон' 'moved to the background')
    else
      status=$(jq -r '.status // "?"' "$json")
      since=$(jq -r '.statusUpdatedAt // empty' "$json")
      if [ "$status" = busy ]; then
        status=$Y$status${since:+ $(ago "$since")}$N
      elif [ -n "$since" ]; then
        status="$status $(ago "$since")"
        [ $(( $(date +%s) - since / 1000 )) -lt 1800 ] && status="$status, ${Y}$(t 'с ней недавно работали' 'worked with recently')${N}"
      fi
    fi
    case $(ps -o stat= -p "$pid" 2>/dev/null) in
      T*) status="$status, ${Y}$(t 'приостановлена' 'suspended') (Ctrl-Z)${N}" ;;
    esac
    printf "      PID %-6s ${L}$(t '«%s»' '"%s"')${N}  %s  $(t с since) %s, %s%s\n" "$pid" "$name" "$cwd" "$started" "$status" "$mark"
    running "$pid" | while IFS= read -r cmd; do
      printf "        ${Y}$(t 'идёт команда:' 'running:')${N} %s\n" "$cmd"
    done
    if [ -n "$job" ]; then
      tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
      printf "        $(t 'это её прежний терминал (%s); сама она — задача %s: %s' 'this is its former terminal (%s); the session itself is job %s: %s')\n" \
        "${tty:-?}" "$job" "$(parked "$job")"
    fi
  else
    printf "      PID %-6s $(t с since) %s  %s%s\n" "$pid" "$started" \
      "$(pty_host "$pid" || short "$pid")" "$mark"
  fi
}

holders() { # PID процессов, держащих файл или каталог: открыт или назван в argv
  { if [ -d "$1" ]; then lsof -t +D "$1"; else lsof -t "$1"; fi; pgrep -f "$1"; } \
    2>/dev/null | sort -un
}

# ── Claude Code ───────────────────────────────────────────────────────────

claude_files() { # claude_files путь — что занимает версия: бандл, на который
  # ведёт её ссылка (с 2.1.349), иначе она сама
  local dest
  if [ -L "$1" ]; then
    dest=$(readlink "$1")
    dest=${dest#"$CLAUDE_DIR/"}
    case $dest in
      bundles/*/claude.app/Contents/MacOS/claude)
        printf '%s\n' "$CLAUDE_DIR/${dest%%/claude.app/*}"
        return ;;
    esac
  fi
  printf '%s\n' "$1"
}

claude_report() {
  claude_active=$(basename "$(readlink "$CLAUDE_LINK")")
  claude_free=()
  echo "${H}${B}Claude Code:${b} $(t активна active) ${B}$claude_active${b}, $(t 'в npm latest' 'npm latest') ${B}${claude_latest:-?}${b}${N}"
  local f v files pids pid
  for f in "$CLAUDE_DIR"/*; do
    [ -e "$f" ] || continue
    v=$(basename "$f")
    [ "$v" = bundles ] && [ ! -L "$f" ] && continue
    files=$(claude_files "$f")
    pids=$(holders "$files")
    if [ "$v" = "$claude_active" ]; then
      printf "  ${G}${B}%-10s${b} %5s  $(t 'активная, сессий:' 'active, sessions:') %s${N}\n" "$v" "$(size "$files")" "$(echo "$pids" | grep -c .)"
    elif [ -n "$pids" ]; then
      printf "  ${Y}${B}%-10s${b} %5s  $(t 'старая, держат:' 'old, held by:')${N}\n" "$v" "$(size "$files")"
      describe_all $pids
    else
      printf "  ${C}${B}%-10s${b} %5s  $(t 'старая, свободна' 'old, free')${N}\n" "$v" "$(size "$files")"
      claude_free+=("$v")
    fi
  done
}

claude_latest=$(latest @anthropic-ai/claude-code)
claude_report
if [ -n "$claude_latest" ] && newer "$claude_latest" "$claude_active"; then
  if offer "$(t 'обновить Claude Code до' 'update Claude Code to') $claude_latest" claude update; then
    echo; claude_report
  fi
fi

# ── Codex ─────────────────────────────────────────────────────────────────
# Окно и сервер — разные вещи с похожими номерами. Окно — npm-пакет: из него
# запускаются и TUI, и `codex exec`. TUI ходит к активному серверу через
# сокет, а exec работает сам и держит рядом codex-code-mode-host из того же
# пакета. `npm install` сносит старый пакет целиком, вместе с этим соседом,
# поэтому при живом exec обновление окна не предлагается вовсе.

echo
codex_window=$(codex --version 2>/dev/null | awk '{print $NF}')
codex_latest=$(latest @openai/codex)
daemon_active=$(basename "$(readlink "$DAEMON_DIR/current")")
echo "${H}${B}Codex, $(t окно window)${b} ($(t npm-пакет 'npm package')): ${B}${codex_window:-?}${b}, $(t 'в npm latest' 'npm latest') ${B}${codex_latest:-?}${b}${N}"

exec_running=
# Пакет платформы: codex-darwin-arm64 на Mac, codex-linux-x64 на Linux.
window_procs=$(pgrep -f '@openai/codex-(darwin|linux)-[^/]*/vendor/.*/bin/codex' | sort -n)
if [ -n "$window_procs" ]; then
  echo "  $(t 'запущено из пакета:' 'running from the package:')"
  for pid in $window_procs; do
    cmd=$(short "$pid")
    bin=$(lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)
    # Linux без lsof: /proc/<pid>/exe удалённого бинаря кончается « (deleted)».
    [ -n "$bin" ] || bin=$(readlink "/proc/$pid/exe" 2>/dev/null)
    note=
    if [ -n "$bin" ] && [ ! -e "$bin" ]; then
      note="  ${R}[$(t 'бинарь удалён обновлением — перезапустить' 'binary removed by an update — restart')]${N}"
    fi
    # exec or its alias e, options before it too: codex -m <model> e … Its
    # word anywhere after codex, in the whole line: the one shown is cut at
    # 90 characters. A prompt that holds one only puts the update off.
    args=$(ps -o command= -p "$pid" 2>/dev/null)
    case " ${args#*/bin/codex} " in *' exec '* | *' e '*) exec_running+=" $pid" ;; esac
    printf "      PID %-6s $(t с since) %s  %s%s\n" "$pid" \
      "$(ps -o lstart= -p "$pid" | awk '{print $3, $2, substr($4, 1, 5)}')" "$cmd" "$note"
  done
fi

if [ -n "$codex_latest" ] && [ -n "$codex_window" ] && newer "$codex_latest" "$codex_window"; then
  if [ -n "$exec_running" ]; then
    echo "  ${Y}→ $(t "обновление окна до $codex_latest отложено: идёт codex exec" "updating the window to $codex_latest is put off: codex exec is running") (PID$exec_running).${N}"
    echo "    $(t 'npm снесёт старый пакет, а с ним codex-code-mode-host, которым exec пользуется.' 'npm would remove the old package, and with it the codex-code-mode-host that exec uses.')"
  else
    [ -n "$window_procs" ] && echo "  $(t "открытые окна останутся на $codex_window до перезапуска" "open windows stay on $codex_window until restarted")"
    offer "$(t 'обновить окно Codex до' 'update the Codex window to') $codex_latest" npm install -g "@openai/codex@$codex_latest"
  fi
fi

echo
echo "${H}${B}Codex, $(t сервер server)${b} (app-server-daemon): $(t активен active) ${B}${daemon_active%%-*}${b}${N}"
daemon_free=()
for d in "$DAEMON_DIR"/releases/*; do
  [ -d "$d" ] || continue
  v=$(basename "$d")
  pids=$(holders "$d")
  if [ "$v" = "$daemon_active" ]; then
    printf "  ${G}${B}%-10s${b} %5s  $(t 'активный, процессов:' 'active, processes:') %s${N}\n" "${v%%-*}" "$(size "$d")" "$(echo "$pids" | grep -c .)"
  elif [ -n "$pids" ]; then
    printf "  ${Y}${B}%-10s${b} %5s  $(t 'старый, держат:' 'old, held by:')${N}\n" "${v%%-*}" "$(size "$d")"
    describe_all $pids
  else
    printf "  ${C}${B}%-10s${b} %5s  $(t 'старый, свободен' 'old, free')${N}\n" "${v%%-*}" "$(size "$d")"
    daemon_free+=("$v")
  fi
done
if [ ${#daemon_free[@]} -gt 0 ]; then
  echo "  ($(t 'окна ходят к активному серверу, exec работает из npm-пакета —' 'windows talk to the active server, and exec runs from the npm package:')"
  echo "   $(t 'свободный каталог старого сервера не нужен ни тем, ни другим' 'neither needs the free folder of an old server'))"
fi

if [ $mode = summary ]; then
  for v in "${claude_free[@]+"${claude_free[@]}"}"; do
    printf 'claude %s %s\n' "$v" "$(du -sk "$(claude_files "$CLAUDE_DIR/$v")" | cut -f1)" >&3
  done
  for v in "${daemon_free[@]+"${daemon_free[@]}"}"; do
    printf 'codex-server %s %s\n' "${v%%-*}" "$(du -sk "$DAEMON_DIR/releases/$v" | cut -f1)" >&3
  done
  exit 0
fi

# ── Уборка ────────────────────────────────────────────────────────────────

remove() { # remove путь... — снести все, если все ещё свободны
  local p
  for p in "$@"; do
    if [ -n "$(holders "$p")" ]; then
      echo "    ${Y}$(t "пропущено: $(basename "$p") успел занять процесс" "skipped: a process took $(basename "$p") meanwhile")${N}"
      return
    fi
  done
  for p in "$@"; do
    rm -rf "$p" && echo "    ${G}$(t удалено: removed:)${N} $p"
  done
}

if [ ${#claude_free[@]} -gt 0 ] || [ ${#daemon_free[@]} -gt 0 ]; then
  echo
  echo "${H}${B}$(t 'Свободные старые версии:' 'Free old versions:')${b}${N}"
  for v in "${claude_free[@]+"${claude_free[@]}"}"; do
    files=$(claude_files "$CLAUDE_DIR/$v")
    if [ "$files" = "$CLAUDE_DIR/$v" ]; then
      offer "$(t удалить delete) Claude Code $v ($(size "$files"))" remove "$files"
    else
      offer "$(t удалить delete) Claude Code $v ($(size "$files"))" remove "$files" "$CLAUDE_DIR/$v"
    fi
  done
  for v in "${daemon_free[@]+"${daemon_free[@]}"}"; do
    offer "$(t 'удалить сервер Codex' 'delete Codex server') ${v%%-*} ($(size "$DAEMON_DIR/releases/$v"))" \
      remove "$DAEMON_DIR/releases/$v"
  done
fi

# Терминал окна закрывается, как только скрипт выйдет; без паузы отчёт
# пропадает непрочитанным (слово владельца 2026-11-09 «надо сделать паузу,
# чтобы можно было прочитать. по нажатию любой клавиши закрыть»).
if [ $pause = 1 ] && [ -t 0 ]; then
  echo
  read -rsn1 -p "$(t 'Нажми любую клавишу, чтобы закрыть' 'Press any key to close')" </dev/tty
  echo
fi
exit 0
