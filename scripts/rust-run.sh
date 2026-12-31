#!/bin/sh
# Único sitio que sabe dónde están los binarios de rust/:
#   rust-run.sh <binario> [argumentos…] [--fallback orden…]
# Usa el instalado por scripts/rust-install.sh; si no está, el recién compilado en el repo; si
# tampoco, la orden de respaldo (sin respaldo sale con 127). Lo que falta se anota en el journal
# (journalctl --user -t quantum), una vez por sesión.
repo="$(dirname "$(dirname "$(readlink -f "$0")")")"
name="$1"
shift
for bin in "$HOME/.local/lib/quantum/$name" "$repo/rust/target/release/$name"; do
    [ -x "$bin" ] || continue
    # quita de "$@" todo desde --fallback
    n=$# keep=1
    while [ "$n" -gt 0 ]; do
        a="$1"
        shift
        n=$((n - 1))
        [ "$a" = --fallback ] && keep=
        [ -n "$keep" ] && set -- "$@" "$a"
    done
    exec "$bin" "$@"
done

what="$name $1"
while [ $# -gt 0 ] && [ "$1" != --fallback ]; do shift; done
[ $# -gt 0 ] && shift
msg="falta $what: ${1:+se usa el respaldo ($1); }ejecuta scripts/rust-install.sh"
echo "$msg" >&2
mark="${XDG_RUNTIME_DIR:-/tmp}/quantum-missing-$(echo "$what" | tr -c 'a-zA-Z0-9\n' _)"
if [ ! -e "$mark" ]; then
    : > "$mark"
    logger -t quantum -p user.warning -- "$msg"
fi
[ $# -gt 0 ] && exec "$@"
exit 127
