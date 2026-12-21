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

RPM="$(find "${ROOT}/RPMS" -name 'nmsprime-auto-updates-0.1.0-3*.rpm' | head -1)"
[[ -n "${RPM}" && -f "${RPM}" ]] || fail "nmsprime-auto-updates 0.1.0 RPM was not built"

name_version="$(rpm -qp --qf '%{NAME} %{VERSION}' "${RPM}")"
[[ "${name_version}" == "nmsprime-auto-updates 0.1.0" ]] \
	|| fail "built package is ${name_version}"
pass "package is named nmsprime-auto-updates 0.1.0"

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
printf '%s\n' "${files}" | grep -q '/etc/needrestart/conf.d/nmsprime-auto-updates.conf' \
	|| fail "RPM does not ship the needrestart drop-in"
pass "RPM ships the runner and timer"

timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout ./usr/lib/systemd/system/nmsprime-auto-updates.timer 2>/dev/null || true)"
if [[ -z "${timer}" ]]; then
	timer="$(rpm2cpio "${RPM}" | cpio -i --quiet --to-stdout usr/lib/systemd/system/nmsprime-auto-updates.timer)"
fi
printf '%s\n' "${timer}" | grep -q 'OnCalendar=\*-\*-\* 00/2:00:00' \
	|| fail "timer is not every two hours"
printf '%s\n' "${timer}" | grep -q 'RandomizedDelaySec=20m' \
	|| fail "timer does not add up to 20 minutes of random delay"
pass "checks run every two hours plus up to 20 minutes of random delay"

scripts="$(rpm -qp --scripts "${RPM}")"
printf '%s\n' "${scripts}" | grep -q 'systemctl enable --now nmsprime-auto-updates.timer' \
	|| fail "installing the RPM does not enable the timer"
printf '%s\n' "${scripts}" | grep -q 'dnf-automatic.timer' \
	|| fail "install scripts do not keep the stock dnf-automatic timer off"
pass "installing the RPM enables the policy and leaves the stock timer off"

if rpm -q nmsprime-auto-updates >/dev/null 2>&1; then
	fail "nmsprime-auto-updates is installed on this VM"
fi
pass "RPM was built and is not installed on this VM"
