# Sourced by the harness scripts on the test Mac.
HARNESS=${HARNESS:-$HOME/owl-dev/tests/mini}
OWL_APP=${OWL_APP:-$HOME/owl-dev/build/Owl.app/Contents/MacOS/Owl}
OWL_RT=${OWL_RT:-/tmp/owl-rt}
RUN=${RUN:-/tmp/owl-run}
PREFIX=${PREFIX:-/opt/local}
export HARNESS OWL_APP OWL_RT RUN PREFIX
PATH=$HARNESS:$PREFIX/bin:$PREFIX/sbin:/usr/bin:/bin:/usr/sbin:/sbin
export PATH

console_user() { stat -f %Su /dev/console; }
loginwindow_pid() {
    ps -axo pid=,comm= | awk '$2 ~ /loginwindow$/ { print $1; exit }'
}
