#!/bin/bash
# Inspect the built RPM without installing it on this VM.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEC="${ROOT}/SPECS/nmsprime-auto-updates.spec"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

pass() {
	echo "PASS: $*"
}

cd "${ROOT}"
rpmbuild -ba "${SPEC}" >/tmp/nmsprime-auto-updates-rpmbuild.log

RPM="$(find "${ROOT}/RPMS" -name 'nmsprime-auto-updates-0.1.0-7*.rpm' | head -1)"
[[ -n "${RPM}" && -f "${RPM}" ]] || fail "nmsprime-auto-updates 0.1.0-7 RPM was not built"

name_version_release="$(rpm -qp --qf '%{NAME} %{VERSION}-%{RELEASE}' "${RPM}")"
[[ "${name_version_release}" == "nmsprime-auto-updates 0.1.0-7" ]] \
	|| fail "built package is ${name_version_release}"
pass "package is named nmsprime-auto-updates 0.1.0-7"

requires="$(rpm -qpR "${RPM}")"
printf '%s\n' "${requires}" | grep -q '^dnf-automatic' \
	|| fail "package does not require dnf-automatic"
printf '%s\n' "${requires}" | grep -q '^needrestart' \
	|| fail "package does not require needrestart"
printf '%s\n' "${requires}" | grep -q 'nmsprime-base' \
	&& fail "package depends on nmsprime-base"
pass "install stays explicit and does not depend on nmsprime-base"

files="$(rpm -qlp "${RPM}")"
printf '%s\n' "${files}" | grep -q '/usr/libexec/nmsprime-auto-updates' \
	|| fail "RPM does not ship the runner"
printf '%s\n' "${files}" | grep -q 'nmsprime-auto-updates.timer' \
	|| fail "RPM does not ship the timer"
printf '%s\n' "${files}" | grep -q 'nmsprime-auto-updates-reboot.timer' \
	|| fail "RPM does not ship the night reboot timer"
printf '%s\n' "${files}" | grep -q 'nmsprime-auto-updates-reboot.service' \
	|| fail "RPM does not ship the night reboot service"
printf '%s\n' "${files}" | grep -q '/etc/needrestart/conf.d/nmsprime-auto-updates.conf' \
	|| fail "RPM does not ship the needrestart drop-in"
printf '%s\n' "${files}" | grep -q '/etc/needrestart/conf.d/nmsprime-auto-updates-blacklist.conf' \
	|| fail "RPM does not ship the needrestart blacklist drop-in"
pass "RPM ships the runner and timer"

runner="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout ./usr/libexec/nmsprime-auto-updates 2>/dev/null || true)"
if [[ -z "${runner}" ]]; then
	runner="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout usr/libexec/nmsprime-auto-updates)"
fi
printf '%s\n' "${runner}" | grep -q 'NEEDRESTART-SVC:' \
	|| fail "RPM runner does not decide the night reboot from leftover stale services"
printf '%s\n' "${runner}" | grep -q -- '--reboot-if-due' \
	|| fail "RPM runner does not include the 05:50 reboot path"
printf '%s\n' "${runner}" | grep -q 'automatic service restart retry failed' \
	|| fail "RPM runner does not retry service restarts at 05:50"
printf '%s\n' "${runner}" | grep -q 'update.lock' \
	|| fail "RPM runner does not hold an update lock"
printf '%s\n' "${runner}" | grep -q 'waiting for the active update run to finish' \
	|| fail "RPM runner does not wait for an active update before the night reboot"
printf '%s\n' "${runner}" | grep -q 'saving uncommitted changes in /etc before installing security updates' \
	|| fail "RPM runner does not commit /etc before installing security updates"
printf '%s\n' "${runner}" | grep -q 'committing changes in /etc after installing security updates' \
	|| fail "RPM runner does not commit /etc after installing security updates"
printf '%s\n' "${runner}" | grep -q -- '--disableplugin=etckeeper,needrestart' \
	|| fail "RPM runner does not disable the needrestart plugin on its own dnf upgrades"
printf '%s\n' "${runner}" | grep -q 'cache_installed_origins' \
	|| fail "RPM runner does not cache installed package origins"
printf '%s\n' "${runner}" | grep -q 'refresh_installed_origins' \
	|| fail "RPM runner does not refresh cached origins after official updates"
pass "RPM contains the 0.1.0-7 runtime fixes"

needrestart_dropin="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout ./etc/needrestart/conf.d/nmsprime-auto-updates-blacklist.conf 2>/dev/null || true)"
if [[ -z "${needrestart_dropin}" ]]; then
	needrestart_dropin="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout etc/needrestart/conf.d/nmsprime-auto-updates-blacklist.conf)"
fi
printf '%s\n' "${needrestart_dropin}" | grep -q 'blacklist_rc' \
	|| fail "needrestart drop-in does not blacklist the auto-update services"
printf '%s\n' "${needrestart_dropin}" | grep -q 'nmsprime-auto-updates' \
	|| fail "needrestart drop-in does not name the auto-update services"
pass "needrestart ignores the auto-update services"

timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout ./usr/lib/systemd/system/nmsprime-auto-updates.timer 2>/dev/null || true)"
if [[ -z "${timer}" ]]; then
	timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout usr/lib/systemd/system/nmsprime-auto-updates.timer)"
fi
printf '%s\n' "${timer}" | grep -q 'OnCalendar=\*-\*-\* 01/2:00:00' \
	|| fail "timer is not on odd hours every two hours"
printf '%s\n' "${timer}" | grep -q 'OnCalendar=\*-\*-\* 00/2:00:00' \
	&& fail "timer still runs on even hours"
printf '%s\n' "${timer}" | grep -q 'RandomizedDelaySec=20m' \
	|| fail "timer does not add up to 20 minutes of random delay"
printf '%s\n' "${timer}" | grep -q 'Persistent=true' \
	|| fail "missed update run would not catch up"
pass "checks run on odd hours every two hours plus up to 20 minutes of random delay"

reboot_timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout ./usr/lib/systemd/system/nmsprime-auto-updates-reboot.timer 2>/dev/null || true)"
if [[ -z "${reboot_timer}" ]]; then
	reboot_timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout usr/lib/systemd/system/nmsprime-auto-updates-reboot.timer)"
fi
printf '%s\n' "${reboot_timer}" | grep -q 'OnCalendar=\*-\*-\* 05:50:00 Europe/Berlin' \
	|| fail "reboot timer is not at 05:50 Europe/Berlin"
printf '%s\n' "${reboot_timer}" | grep -q 'Unit=nmsprime-auto-updates-reboot.service' \
	|| fail "reboot timer starts the update run instead of the reboot service"
printf '%s\n' "${reboot_timer}" | grep -q 'RandomizedDelaySec=20m' \
	|| fail "reboot timer does not add up to 20 minutes of random delay"
printf '%s\n' "${reboot_timer}" | grep -q 'Persistent=false' \
	|| fail "missed reboot window would fire immediately after boot"
pass "night reboot uses the 05:50-06:10 window and waits if that window was missed"

scripts="$(rpm -qp --scripts "${RPM}")"
printf '%s\n' "${scripts}" | grep -q 'systemctl enable --now nmsprime-auto-updates.timer' \
	|| fail "installing the RPM does not enable the timer"
printf '%s\n' "${scripts}" | grep -q 'nmsprime-auto-updates-reboot.timer' \
	|| fail "installing the RPM does not enable the night reboot timer"
printf '%s\n' "${scripts}" | grep -q 'dnf-automatic.timer' \
	|| fail "install scripts do not keep the stock dnf-automatic timer off"
pass "installing the RPM enables the policy and leaves the stock timer off"

pass "RPM was built"
