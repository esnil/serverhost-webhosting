#!/usr/bin/env bash
#
# rensa.sh — släng runnercontainrarnas skrivlager. KÖRS PÅ VPS:en, av cron varje natt.
#
# Varför: "efemär" gäller registreringen hos GitHub, inte filsystemet. `restart: unless-stopped`
# startar om SAMMA container efter varje jobb, så _work och /tmp (pytest, Chromium) växer tills
# containern återskapas. Mätt: 38 GB efter 14 h (2026-11-06), 33 GB efter tio dagar (2026-12-31).
# Paketcacharna ligger i namngivna volymer och påverkas inte.
#
#   rensa.sh             # återskapa de runners som är lediga
#   rensa.sh --torrkor   # säg bara vad som skulle göras
#
# En runner mitt i ett jobb hoppas över och tas nästa natt. Mellan kollen och omstarten finns en
# lucka på någon sekund där ett nytt jobb kan hinna starta; det avbryts då och får köras om.
#
# Mäter med df, aldrig `docker ps -s`, `docker system df` eller `docker diff` (se README § Disken).
set -uo pipefail

DIR=/opt/hosting/apps/ci-runner
TORR=0
[ "${1:-}" = "--torrkor" ] && TORR=1
cd "$DIR" || exit 1

ledigt() { df --output=avail -BG / | tail -1 | tr -dc 0-9; }

echo "$(date '+%F %T')  ledigt före: $(ledigt) GB"
rc=0
for par in "ci-runner:runner:RUNNER_IMAGE_TAG" "ci-runner-gate:gate-runner:GATE_IMAGE_TAG"; do
    IFS=: read -r container service taggvar <<<"$par"
    bild="$(docker inspect -f '{{.Config.Image}}' "$container" 2>/dev/null)" \
        || { echo "  $container: saknas, hoppar över"; continue; }
    # Runner.Worker finns bara medan ett jobb kör. En container i omstartsloop ger fel från
    # `docker top` och räknas som ledig.
    if docker top "$container" 2>/dev/null | grep -q 'Runner\.Worker'; then
        echo "  $container: kör ett jobb, hoppar över"; continue
    fi
    if [ "$TORR" = "1" ]; then echo "  $container: ledig, skulle återskapas på $bild"; continue; fi
    # Taggen skickas med: efter en rollback kör containern en annan tagg än :local, och utan
    # den här raden hade städningen tyst flyttat tillbaka den.
    if env "$taggvar=${bild##*:}" docker compose up -d --no-deps --force-recreate "$service" >/dev/null 2>&1; then
        echo "  $container: återskapad på $bild"
    else
        echo "  $container: MISSLYCKADES"; rc=1
    fi
done
echo "$(date '+%F %T')  ledigt efter: $(ledigt) GB"
exit "$rc"
