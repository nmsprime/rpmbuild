#!/bin/bash
# Tests drive the auto-update runner with a stubbed package manager.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNNER="${ROOT}/SOURCES/nmsprime-auto-updates/nmsprime-auto-updates"
CONF="${ROOT}/SOURCES/nmsprime-auto-updates/automatic.conf"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

pass() {
	echo "PASS: $*"
}

setup_stub() {
	STUBDIR="$(mktemp -d)"
	STUB_LOG="${STUBDIR}/dnf-automatic.log"
	REBOOT_LOG="${STUBDIR}/reboot.log"
	cat > "${STUBDIR}/dnf-automatic" << EOF
#!/bin/bash
set -euo pipefail
conf="\${1:-}"
printf '%s\n' "\$*" > "${STUB_LOG}.args"
if [[ -n "\$conf" && -f "\$conf" ]]; then
	cp "\$conf" "${STUB_LOG}.conf"
fi
if [[ "\${STUB_DNF_AUTOMATIC_FAIL:-0}" == "1" ]]; then
	echo "stub dnf-automatic failed" >&2
	exit 1
fi
exit 0
EOF
	chmod +x "${STUBDIR}/dnf-automatic"
	cat > "${STUBDIR}/reboot" << EOF
#!/bin/bash
printf '%s\n' "\$*" > "${REBOOT_LOG}"
exit 0
EOF
	chmod +x "${STUBDIR}/reboot"
}

teardown_stub() {
	rm -rf "${STUBDIR}"
}

run_runner() {
	NMSPRIME_AUTO_UPDATES_CONF="${CONF}" \
	NMSPRIME_AUTO_UPDATES_DNF_AUTOMATIC="${STUBDIR}/dnf-automatic" \
	NMSPRIME_AUTO_UPDATES_REBOOT="${STUBDIR}/reboot" \
	STUB_DNF_AUTOMATIC_FAIL="${STUB_DNF_AUTOMATIC_FAIL:-0}" \
	"${RUNNER}"
}

test_official_security_updates_are_applied() {
	setup_stub
	local output
	output="$(run_runner)"
	[[ -f "${STUB_LOG}.conf" ]] || fail "runner did not apply official updates through dnf-automatic"
	grep -Eq '^upgrade_type[[:space:]]*=[[:space:]]*security$' "${STUB_LOG}.conf" \
		|| fail "official updates were not limited to security advisories"
	grep -Eq '^apply_updates[[:space:]]*=[[:space:]]*yes$' "${STUB_LOG}.conf" \
		|| fail "official security updates were not applied"
	grep -Eq '^reboot[[:space:]]*=[[:space:]]*never$' "${STUB_LOG}.conf" \
		|| fail "dnf-automatic was allowed to reboot"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "runner rebooted after official updates"
	pass "official security updates are applied without reboot"
	teardown_stub
}

test_nmsprime_packages_are_not_updated() {
	setup_stub
	cat > "${STUBDIR}/origins" << 'EOF'
prometheus|nmsprime-os
icinga2|nmsprime-os
nmsprime-base|nmsprime-os
php|remi-modular
EOF
	NMSPRIME_AUTO_UPDATES_ORIGINS="${STUBDIR}/origins" run_runner >/dev/null
	[[ -f "${STUB_LOG}.conf" ]] || fail "runner did not give dnf-automatic a config"
	grep -Eq '^upgrade_type[[:space:]]*=[[:space:]]*security$' "${STUB_LOG}.conf" \
		|| fail "untagged nmsprime-os and nmsprime-prime updates were not left out"
	grep -E '^excludepkgs[[:space:]]*=' "${STUB_LOG}.conf" | grep -q 'nmsprime-\*' \
		|| fail "nmsprime-* packages were not excluded"
	grep -E '^excludepkgs[[:space:]]*=' "${STUB_LOG}.conf" | grep -q 'prometheus' \
		|| fail "packages installed from nmsprime-os were not excluded"
	grep -E '^excludepkgs[[:space:]]*=' "${STUB_LOG}.conf" | grep -q 'icinga2' \
		|| fail "packages installed from nmsprime-os were not excluded"
	grep -E '^excludepkgs[[:space:]]*=' "${STUB_LOG}.conf" | grep -q 'php' \
		&& fail "packages from other repos were excluded"
	pass "nmsprime packages are not updated"
	teardown_stub
}

test_noop_run_exits_cleanly() {
	setup_stub
	local output status
	set +e
	output="$(run_runner)"
	status=$?
	set -e
	[[ "$status" -eq 0 ]] || fail "no-op run exited ${status}"
	[[ -n "$output" ]] || fail "no-op run produced no log"
	pass "a run with nothing to install exits cleanly"
	teardown_stub
}

test_failed_update_is_logged_and_retried_later() {
	setup_stub
	local output status
	set +e
	output="$(STUB_DNF_AUTOMATIC_FAIL=1 run_runner)"
	status=$?
	set -e
	[[ "$status" -ne 0 ]] || fail "failed update exited 0"
	printf '%s\n' "$output" | grep -qi 'fail' || fail "failed update was not logged"
	printf '%s\n' "$output" | grep -qi 'retry' || fail "failed update did not say it would retry"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed update rebooted the VM"
	pass "failed update is logged, skips reboot, and retries later"
	teardown_stub
}

test_run_is_logged() {
	setup_stub
	local output
	output="$(run_runner)"
	printf '%s\n' "$output" | grep -q 'nmsprime-auto-updates\|official security update' \
		|| fail "run was not logged"
	pass "each run is logged"
	teardown_stub
}

test_official_security_updates_are_applied
test_nmsprime_packages_are_not_updated
test_noop_run_exits_cleanly
test_failed_update_is_logged_and_retried_later
test_run_is_logged
