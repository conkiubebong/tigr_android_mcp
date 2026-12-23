# Which way of sending two taps does Android take for a double click?
# Runs on the phone, with a focused, centred text field already open at Y:
#   sh double_click_matrix.sh X Y [TRIALS] [METHODS]   (METHODS: "tap motion uinput")
# Each trial fills the field with one word, double taps it and types X: if the word was
# selected the field becomes just "X".
X=$1; Y=$2; N=${3:-4}; M=${4:-"tap motion uinput"}
cd /data/local/tmp || exit 1
rm -f tigr-d.xml
now() { date +%s%3N; }
down() { echo "{\"id\":1,\"command\":\"inject\",\"events\":[3,47,0,3,57,$1,3,53,$X,3,54,$Y,1,330,1,0,0,0]}" >&4; }
up() { echo '{"id":1,"command":"inject","events":[3,57,-1,1,330,0,0,0,0]}' >&4; }
# uinput's own "delay" command did not hold events back on Android 16, so wait in the shell.
wait_ms() { sleep $(printf '%d.%03d' $(($1 / 1000)) $(($1 % 1000))); }

gesture_tap() { input tap $X $Y; sleep $1; input tap $X $Y; }
gesture_motion() {
  input motionevent DOWN $X $Y; input motionevent UP $X $Y; sleep $1
  input motionevent DOWN $X $Y; input motionevent UP $X $Y
}
gesture_uinput() { down 1; wait_ms 30; up; wait_ms $1; down 2; wait_ms 30; up; }

field() { uiautomator dump tigr-d.xml >/dev/null 2>&1; grep -o '<node[^>]*class="android.widget.EditText"[^>]*>' tigr-d.xml | grep -o ' text="[^"]*"' | head -1 | cut -d'"' -f2; }

run() { # method gap
  ok=0; total=0; other=""
  i=0
  while [ $i -lt $N ]; do
    i=$((i+1))
    input keycombination CTRL_LEFT A; input keyevent DEL; input text mmmmmmmmmm; sleep 0.5
    s=$(now); gesture_$1 $2; e=$(now)
    sleep 1
    input text X; sleep 0.3
    r=$(field)
    total=$((total+e-s))
    if [ "$r" = X ]; then ok=$((ok+1)); else other="$r"; fi
  done
  if [ $1 = uinput ]; then shell_ms="-"; else shell_ms=$((total/N)); fi
  echo "$1 gap=$2 double=$ok/$N gesture_ms=$shell_ms sample_failure=$other"
}

case $M in *tap*) for g in 0 0.05 0.1 0.15 0.25 0.35; do run tap $g; done ;; esac
case $M in *motion*) for g in 0 0.05 0.1 0.15 0.25; do run motion $g; done ;; esac

# uinput keeps the virtual device only while its input stays open, so the whole uinput part
# feeds it through a pipe: fd 4 is the command stream, everything else goes to stderr.
# (The shell user may not create a fifo in /data/local/tmp.)
uinput_part() {
  exec 4>&1 1>&2
  echo '{"id":1,"command":"register","name":"tigr-touch","vid":6353,"pid":4660,"bus":"usb","configuration":[{"type":"UI_SET_EVBIT","data":["EV_KEY","EV_ABS"]},{"type":"UI_SET_KEYBIT","data":["BTN_TOUCH"]},{"type":"UI_SET_ABSBIT","data":["ABS_MT_SLOT","ABS_MT_TRACKING_ID","ABS_MT_POSITION_X","ABS_MT_POSITION_Y"]},{"type":"UI_SET_PROPBIT","data":["INPUT_PROP_DIRECT"]}],"abs_info":[{"code":"ABS_MT_SLOT","info":{"value":0,"minimum":0,"maximum":9,"fuzz":0,"flat":0,"resolution":0}},{"code":"ABS_MT_TRACKING_ID","info":{"value":0,"minimum":0,"maximum":65535,"fuzz":0,"flat":0,"resolution":0}},{"code":"ABS_MT_POSITION_X","info":{"value":0,"minimum":0,"maximum":1079,"fuzz":0,"flat":0,"resolution":0}},{"code":"ABS_MT_POSITION_Y","info":{"value":0,"minimum":0,"maximum":2339,"fuzz":0,"flat":0,"resolution":0}}]}' >&4
  sleep 2
  for g in 10 40 60 100 200 280 350; do run uinput $g; done
  # Timing as the kernel saw it: hold of the first tap, gap, hold of the second.
  node=$(getevent -pl 2>/dev/null | grep -B1 'tigr-touch' | grep -o '/dev/input/event[0-9]*')
  for g in 10 100 280 350; do
    getevent -lt $node > tigr-ev.log 2>&1 &
    ev=$!
    sleep 0.5; gesture_uinput $g; sleep 0.5; kill $ev
    grep BTN_TOUCH tigr-ev.log | awk -v g=$g '{ sub(/\]/, "", $2); t[++n] = $2 } END { if (n == 4) printf "kernel gap=%s: hold1=%.0fms gap=%.0fms hold2=%.0fms\n", g, (t[2]-t[1])*1000, (t[3]-t[2])*1000, (t[4]-t[3])*1000; else print "kernel gap=" g ": events=" n }'
  done
}
case $M in *uinput*) uinput_part | uinput - ;; esac

input keycombination CTRL_LEFT A; input keyevent DEL; input keyevent HOME
rm -f tigr-d.xml tigr-ev.log
