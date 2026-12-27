# Start Harman's usb_boot and make sure it watches USB. Sourced by usb-ramboot.sh and usb-flash.sh.
#
# After its start usb_boot waits for the signal that somebody has connected to its console, and only then begins to watch USB.
# A console that connects too early (about 1 start in 13) is never noticed: usb_boot then sleeps forever and no speaker reaches
# it. So: connect only once it is waiting, then look whether it really watches, and start it again if not.

usb_wakes(){ awk '/^voluntary/ {print $2}' "/proc/$1/status" 2>/dev/null || echo 0; }
usb_threads(){ ls "/proc/$1/task" 2>/dev/null | wc -l; }

# usb_tool <file for its output, or -> <command that connects the console once>: returns when it watches USB. Sets usb_pid.
usb_tool(){
  local out=$1 connect=$2 port=${USB_PORT:-8141} hex try i a console
  hex=$(printf ':%04X' "$port")
  for try in 1 2 3 4 5 6; do
    if [ "$out" = - ]; then ./usb_boot 1286 8174 ./ "$port" "${TERMCMD:-true}" &
    else ./usb_boot 1286 8174 ./ "$port" "${TERMCMD:-true}" > "$out" 2>&1 & fi
    usb_pid=$!
    for i in $(seq 100); do      # its console is open
      awk -v p="$hex" '$2 ~ p"$" && $4 == "0A" {f=1} END {exit !f}' /proc/net/tcp && break
      kill -0 "$usb_pid" 2>/dev/null || break
      sleep .1
    done
    sleep .5
    "$connect" & console=$!
    # it watches: it has started its worker, and it wakes up again and again to look at USB
    for i in $(seq 30); do [ "$(usb_threads "$usb_pid")" -lt 3 ] || break; sleep .1; done
    if [ "$(usb_threads "$usb_pid")" -ge 3 ]; then
      a=$(usb_wakes "$usb_pid")
      for i in $(seq 50); do [ "$(usb_wakes "$usb_pid")" -lt $((a + 2)) ] || return 0; sleep .1; done
    fi
    echo "usb_boot does not watch USB (start $try), starting it again"
    kill -9 "$usb_pid" 2>/dev/null || true; wait "$usb_pid" 2>/dev/null || true
    kill "$console" 2>/dev/null || true; wait "$console" 2>/dev/null || true
  done
  echo "usb_boot could not be started so that it watches USB" >&2; return 1
}
