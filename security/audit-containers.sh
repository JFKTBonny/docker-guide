#!/usr/bin/env bash
# Audit running containers for risky security settings.
#
# Usage: ./audit-containers.sh [container ...]     (default: all running containers)
#
# Severity:
#   HIGH  can lead to host compromise (privileged, Docker socket, host namespaces...)
#   MED   weakens isolation (root user, added capabilities, ports on all interfaces...)
#   LOW   missing hardening (writable root filesystem, no capability drop...)
#
# Exit code: 1 if any HIGH finding, otherwise 0. Needs only the docker CLI.
set -euo pipefail

if [ "$#" -gt 0 ]; then
  containers=("$@")
else
  mapfile -t containers < <(docker ps -q)
fi

if [ "${#containers[@]}" -eq 0 ]; then
  echo "No running containers."
  exit 0
fi

if [ -t 1 ]; then
  RED=$'\e[31m'; YEL=$'\e[33m'; BLU=$'\e[36m'; GRN=$'\e[32m'; RST=$'\e[0m'
else
  RED=''; YEL=''; BLU=''; GRN=''; RST=''
fi

# shellcheck disable=SC2016  # Go template, not shell expansion
FMT='{{.Name}}|{{.Config.User}}|{{.HostConfig.Privileged}}|{{join .HostConfig.CapAdd ","}}|{{join .HostConfig.CapDrop ","}}|{{.HostConfig.NetworkMode}}|{{.HostConfig.PidMode}}|{{.HostConfig.IpcMode}}|{{.HostConfig.ReadonlyRootfs}}|{{.HostConfig.Memory}}|{{.HostConfig.PidsLimit}}|{{join .HostConfig.SecurityOpt ","}}|{{range .Mounts}}{{.Source}}:{{.RW}},{{end}}|{{range $p, $b := .NetworkSettings.Ports}}{{range $b}}{{.HostIp}}:{{.HostPort}},{{end}}{{end}}|{{.Config.Image}}'

high_total=0; med_total=0; low_total=0

for c in "${containers[@]}"; do
  IFS='|' read -r name user priv capadd capdrop netmode pidmode ipcmode rofs mem pids secopt mounts ports image \
    < <(docker inspect --format "$FMT" "$c")
  name=${name#/}
  findings=()

  add() { findings+=("$1|$2"); }

  # --- HIGH ---
  [ "$priv" = "true" ] && add HIGH "runs with --privileged (almost full host access)"
  IFS=',' read -ra mnts <<< "$mounts"
  for m in "${mnts[@]}"; do
    src=${m%:*}; rw=${m##*:}
    case "$src" in
      /var/run/docker.sock|/run/docker.sock) add HIGH "Docker socket mounted (rw=$rw): equals root on the host" ;;
      /) add HIGH "host root filesystem mounted (rw=$rw)" ;;
      /etc|/proc|/sys|/boot|/root|/var/lib/docker) [ "$rw" = "true" ] && add HIGH "sensitive host path $src mounted read-write" ;;
    esac
  done
  [ "$netmode" = "host" ] && add HIGH "uses the host network namespace (--network host)"
  [ "$pidmode" = "host" ] && add HIGH "uses the host PID namespace (--pid host)"
  [ "$ipcmode" = "host" ] && add HIGH "uses the host IPC namespace (--ipc host)"
  case "$secopt" in
    *seccomp=unconfined*|*seccomp:unconfined*) add HIGH "seccomp disabled (seccomp=unconfined)" ;;
  esac
  # --privileged implies these, so only report them separately when not privileged
  if [ "$priv" != "true" ]; then
    case "$secopt" in
      *apparmor=unconfined*|*apparmor:unconfined*|*label=disable*|*label:disable*) add HIGH "AppArmor/SELinux disabled" ;;
    esac
  fi
  case ",$capadd," in
    *,SYS_ADMIN,*|*,CAP_SYS_ADMIN,*|*,ALL,*) add HIGH "dangerous capability added: $capadd" ;;
    ,,) ;;
    *) add MED "capabilities added: $capadd" ;;
  esac

  # --- MEDIUM ---
  case "$user" in
    ""|root|0|0:*|root:*) add MED "runs as root (no USER in image, no --user)" ;;
  esac
  IFS=',' read -ra prts <<< "$ports"
  open_ports=""
  for p in "${prts[@]}"; do
    [ -z "$p" ] && continue
    ip=${p%:*}; hp=${p##*:}
    case "$ip" in
      ""|0.0.0.0|::|"[::]")
        # IPv4 and IPv6 bindings of the same port are reported once
        case " $open_ports " in *" $hp "*) ;; *) open_ports="$open_ports $hp" ;; esac ;;
    esac
  done
  for hp in $open_ports; do
    add MED "port $hp published on all interfaces (bypasses UFW; bind to 127.0.0.1?)"
  done
  [ "$mem" = "0" ] && add MED "no memory limit (--memory)"

  # --- LOW ---
  [ "$rofs" != "true" ] && add LOW "root filesystem is writable (--read-only)"
  case ",$capdrop," in *,ALL,*) ;; *) add LOW "capabilities not dropped (--cap-drop ALL)" ;; esac
  # Docker renders an unset limit as "<nil>" or "<no value>" depending on the container
  case "$pids" in ""|"<nil>"|"<no value>"|null|0|-1) add LOW "no PID limit (--pids-limit)" ;; esac
  case "$secopt" in *no-new-privileges*) ;; *) add LOW "no-new-privileges not set (unless set in daemon.json)" ;; esac

  echo "${BLU}== $name${RST} ($image)"
  if [ "${#findings[@]}" -eq 0 ]; then
    echo "   ${GRN}no findings${RST}"
  fi
  for f in "${findings[@]}"; do
    sev=${f%%|*}; msg=${f#*|}
    case "$sev" in
      HIGH) echo "   ${RED}HIGH${RST}  $msg"; high_total=$((high_total + 1)) ;;
      MED)  echo "   ${YEL}MED ${RST}  $msg"; med_total=$((med_total + 1)) ;;
      LOW)  echo "   LOW   $msg"; low_total=$((low_total + 1)) ;;
    esac
  done
done

echo
echo "Summary: ${RED}${high_total} HIGH${RST}, ${YEL}${med_total} MED${RST}, ${low_total} LOW across ${#containers[@]} container(s)."
echo "Fixes: docs/08-security-hardening.md and docs/14-docker-security.md"
[ "$high_total" -eq 0 ]
