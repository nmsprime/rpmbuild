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
	: > "${STUBDIR}/upgrades"
	: > "${STUBDIR}/applied"
	: > "${STUBDIR}/order"
	cat > "${STUBDIR}/dnf" << EOF
#!/bin/bash
set -euo pipefail
printf 'dnf %s\n' "\$*" >> "${STUBDIR}/order"
if [[ "\${1:-}" == "-q" ]]; then
	shift
fi
if [[ "\${1:-}" == "repoquery" ]]; then
	if printf '%s\n' "\$*" | grep -q -- '--upgrades'; then
		cat "${STUBDIR}/upgrades"
		exit 0
	fi
	exit 0
fi
if printf '%s\n' "\$*" | grep -q 'upgrade'; then
	for arg in "\$@"; do
		[[ "\$arg" == -* || "\$arg" == "upgrade" || "\$arg" == "-q" ]] && continue
		printf '%s\n' "\$arg" >> "${STUBDIR}/applied"
	done
	exit 0
fi
exit 0
EOF
	chmod +x "${STUBDIR}/dnf"
	cat > "${STUBDIR}/reboot" << EOF
#!/bin/bash
printf '%s\n' "\$*" > "${REBOOT_LOG}"
exit 0
EOF
	chmod +x "${STUBDIR}/reboot"
	: > "${STUBDIR}/needrestart.log"
	cat > "${STUBDIR}/needrestart" << EOF
#!/bin/bash
printf '%s\n' "\$*" > "${STUBDIR}/needrestart.log"
exit 0
EOF
	chmod +x "${STUBDIR}/needrestart"
}

teardown_stub() {
	rm -rf "${STUBDIR}"
}

run_runner() {
	NMSPRIME_AUTO_UPDATES_CONF="${CONF}" \
	NMSPRIME_AUTO_UPDATES_DNF_AUTOMATIC="${STUBDIR}/dnf-automatic" \
	NMSPRIME_AUTO_UPDATES_DNF="${STUBDIR}/dnf" \
	NMSPRIME_AUTO_UPDATES_UPGRADES="${STUBDIR}/upgrades" \
	NMSPRIME_AUTO_UPDATES_REBOOT="${STUBDIR}/reboot" \
	NMSPRIME_AUTO_UPDATES_NEEDRESTART="${STUBDIR}/needrestart" \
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

test_untagged_same_major_minor_patches_are_applied() {
	setup_stub
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
grafana|12.3.2|12.3.11|grafana|untagged
postgresql16|16.10|16.12|pgdg|untagged
EOF
	run_runner >/dev/null
	grep -qx 'php-8.5.14' "${STUBDIR}/applied" || fail "PHP 8.5 patch was not applied"
	grep -qx 'grafana-12.3.11' "${STUBDIR}/applied" || fail "Grafana 12.3 patch was not applied"
	grep -qx 'postgresql16-16.12' "${STUBDIR}/applied" || fail "PostgreSQL 16 patch was not applied"
	pass "untagged same-major.minor patches are applied"
	teardown_stub
}

test_major_or_minor_jumps_are_skipped() {
	setup_stub
	cat > "${STUBDIR}/upgrades" << 'EOF'
grafana|12.3.2|13.4.0|grafana|untagged
telegraf|1.37.1|1.41.0|influxdata|untagged
timescaledb-2-postgresql-16|2.25.2|2.32.3|timescale_timescaledb|untagged
EOF
	run_runner >/dev/null
	grep -q 'grafana' "${STUBDIR}/applied" && fail "Grafana major jump was applied"
	grep -q 'telegraf' "${STUBDIR}/applied" && fail "Telegraf minor jump was applied"
	grep -q 'timescaledb' "${STUBDIR}/applied" && fail "Timescale minor jump was applied"
	pass "major or minor jumps from untagged repos are skipped"
	teardown_stub
}

test_helper_leaves_nmsprime_packages_untouched() {
	setup_stub
	cat > "${STUBDIR}/origins" << 'EOF'
prometheus|nmsprime-os
nmsprime-base|nmsprime-os
custom-tool|nmsprime-prime
php|remi-modular
EOF
	cat > "${STUBDIR}/upgrades" << 'EOF'
prometheus|2.55.0|2.55.1|nmsprime-os|untagged
nmsprime-base|4.0.0|4.0.1|nmsprime-os|untagged
custom-tool|1.0.0|1.0.1|nmsprime-prime|untagged
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	NMSPRIME_AUTO_UPDATES_ORIGINS="${STUBDIR}/origins" run_runner >/dev/null
	grep -q 'prometheus' "${STUBDIR}/applied" && fail "nmsprime-os package was updated"
	grep -q 'nmsprime-base' "${STUBDIR}/applied" && fail "nmsprime-* package was updated"
	grep -q 'custom-tool' "${STUBDIR}/applied" && fail "nmsprime-prime package was updated"
	grep -qx 'php-8.5.14' "${STUBDIR}/applied" || fail "allowed untagged patch was not applied"
	pass "helper leaves nmsprime packages untouched"
	teardown_stub
}

test_official_and_helper_updates_do_not_overlap() {
	setup_stub
	cat > "${STUBDIR}/dnf-automatic" << EOF
#!/bin/bash
printf 'dnf-automatic start\n' >> "${STUBDIR}/order"
sleep 0.2
printf 'dnf-automatic end\n' >> "${STUBDIR}/order"
exit 0
EOF
	chmod +x "${STUBDIR}/dnf-automatic"
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	run_runner >/dev/null
	local official_end helper_start
	official_end="$(grep -n 'dnf-automatic end' "${STUBDIR}/order" | cut -d: -f1)"
	helper_start="$(grep -n 'dnf .*upgrade' "${STUBDIR}/order" | cut -d: -f1)"
	[[ -n "${official_end}" && -n "${helper_start}" ]] || fail "could not observe both update steps"
	[[ "${helper_start}" -gt "${official_end}" ]] || fail "helper update overlapped the official update"
	pass "official and helper updates do not overlap"
	teardown_stub
}

test_successful_restart_does_not_reboot() {
	setup_stub
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	run_runner >/dev/null
	[[ -s "${STUBDIR}/needrestart.log" ]] || fail "affected services were not restarted"
	grep -q -- '-r a' "${STUBDIR}/needrestart.log" \
		|| fail "needrestart was not run in automatic mode"
	grep -q -- '-b' "${STUBDIR}/needrestart.log" \
		&& fail "needrestart batch mode lists services without restarting them"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "successful service restart scheduled a reboot"
	pass "successful service restart leaves the VM running"
	teardown_stub
}

test_official_security_updates_are_applied
test_nmsprime_packages_are_not_updated
test_noop_run_exits_cleanly
test_failed_update_is_logged_and_retried_later
test_run_is_logged
test_untagged_same_major_minor_patches_are_applied
test_major_or_minor_jumps_are_skipped
test_helper_leaves_nmsprime_packages_untouched
test_official_and_helper_updates_do_not_overlap
test_successful_restart_does_not_reboot
