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
printf '%s\n' "\$*" >> "${STUB_LOG}.args"
notify=0
if printf '%s\n' "\$*" | grep -q -- '--no-installupdates'; then
	notify=1
fi
if [[ -n "\$conf" && -f "\$conf" ]] && grep -Eq '^apply_updates[[:space:]]*=[[:space:]]*no$' "\$conf"; then
	notify=1
fi
if [[ "\$notify" == "1" ]]; then
	printf '%s\n' "\$*" > "${STUB_LOG}.preflight.args"
	if [[ -n "\$conf" && -f "\$conf" ]]; then
		cp "\$conf" "${STUB_LOG}.preflight.conf"
	fi
	if [[ "\${STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL:-0}" == "1" || "\${STUB_DNF_AUTOMATIC_FAIL:-0}" == "1" ]]; then
		echo "stub dnf-automatic preflight failed" >&2
		exit 1
	fi
	if [[ "\${STUB_OFFICIAL_UPDATES:-0}" == "1" ]]; then
		printf '%s\n' "The following updates are available on 'test-host':"
		printf '%s\n' "Transaction Summary"
	fi
	exit 0
fi
printf '%s\n' "\$*" > "${STUB_LOG}.args"
if [[ -n "\$conf" && -f "\$conf" ]]; then
	cp "\$conf" "${STUB_LOG}.conf"
fi
if [[ "\${STUB_DNF_AUTOMATIC_FAIL:-0}" == "1" ]]; then
	echo "stub dnf-automatic failed" >&2
	exit 1
fi
if [[ "\${STUB_OFFICIAL_UPDATES:-0}" == "1" ]]; then
	printf '%s\n' "0:openssl-3.0.7-28.el9_4.x86_64" > "${STUBDIR}/packagelist"
	if [[ "\${STUB_ETCKEEPER_DIRTY_AFTER_UPDATE:-0}" == "1" ]]; then
		: > "${STUBDIR}/etckeeper.dirty"
	fi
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
		if [[ "\${STUB_DNF_REPOQUERY_FAIL:-0}" == "1" ]]; then
			echo "stub dnf repoquery failed" >&2
			exit 1
		fi
		cat "${STUBDIR}/upgrades"
		exit 0
	fi
	if printf '%s\n' "\$*" | grep -q -- '--installed'; then
		printf 'installed\n' >> "${STUBDIR}/repoquery-installed.count"
		if [[ -f "${STUBDIR}/origins" ]]; then
			cat "${STUBDIR}/origins"
		fi
		exit 0
	fi
	exit 0
fi
if printf '%s\n' "\$*" | grep -q 'upgrade'; then
	for arg in "\$@"; do
		[[ "\$arg" == -* || "\$arg" == "upgrade" || "\$arg" == "-q" ]] && continue
		printf '%s\n' "\$arg" >> "${STUBDIR}/applied"
	done
	if [[ "\${STUB_DNF_UPGRADE_FAIL:-0}" == "1" ]]; then
		echo "stub dnf upgrade failed" >&2
		exit 1
	fi
	printf '%s\n' "0:php-8.5.14-1.el9.remi.x86_64" > "${STUBDIR}/packagelist"
	if [[ "\${STUB_ETCKEEPER_DIRTY_AFTER_UPDATE:-0}" == "1" ]]; then
		: > "${STUBDIR}/etckeeper.dirty"
	fi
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
	mkdir -p "${STUBDIR}/state"
	cat > "${STUBDIR}/needrestart" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "${STUBDIR}/needrestart.log"
if [[ "\${STUB_NEEDRESTART_FAIL:-0}" == "1" && "\$*" == *"-r a"* && "\$*" != *"-b"* ]]; then
	echo "stub needrestart failed" >&2
	exit 1
fi
if [[ "\${STUB_NEEDRESTART_INSPECT_FAIL:-0}" == "1" && "\$*" == *"-b"* ]]; then
	echo "stub needrestart inspect failed" >&2
	exit 1
fi
if [[ "\${STUB_NEEDRESTART_CLEARS_ON_RESTART:-0}" == "1" && "\$*" == *"-r a"* && "\$*" != *"-b"* ]]; then
	: > "${STUBDIR}/needrestart.cleared"
fi
if [[ -n "\${STUB_NEEDRESTART_OUTPUT:-}" ]]; then
	printf '%s\n' "\${STUB_NEEDRESTART_OUTPUT}"
else
	printf '%s\n' "NEEDRESTART-KSTA: \${STUB_NEEDRESTART_KSTA:-1}"
	if [[ -n "\${STUB_NEEDRESTART_SVC:-}" && ! -f "${STUBDIR}/needrestart.cleared" ]]; then
		printf '%s\n' "\${STUB_NEEDRESTART_SVC}" | while IFS= read -r svc; do
			[[ -n "\$svc" ]] && printf 'NEEDRESTART-SVC: %s\n' "\$svc"
		done
	fi
	if [[ -n "\${STUB_NEEDRESTART_SESS:-}" ]]; then
		printf 'NEEDRESTART-SESS: %s\n' "\${STUB_NEEDRESTART_SESS}"
	fi
fi
exit 0
EOF
	chmod +x "${STUBDIR}/needrestart"
	mkdir -p "${STUBDIR}/etc"
	: > "${STUBDIR}/etckeeper.log"
	printf '%s\n' "0:openssl-3.0.7-27.el9_4.x86_64" > "${STUBDIR}/packagelist"
	cat > "${STUBDIR}/etckeeper" << EOF
#!/bin/bash
set -euo pipefail
printf '%s\n' "\$*" >> "${STUBDIR}/etckeeper.log"
cmd=""
args=()
while [[ \$# -gt 0 ]]; do
	case "\$1" in
		-d)
			shift 2
			;;
		*)
			if [[ -z "\$cmd" ]]; then
				cmd="\$1"
			else
				args+=("\$1")
			fi
			shift
			;;
	esac
done
case "\$cmd" in
	unclean)
		[[ -f "${STUBDIR}/etckeeper.dirty" ]]
		;;
	list-installed)
		cat "${STUBDIR}/packagelist"
		;;
	commit)
		if [[ "\${STUB_ETCKEEPER_COMMIT_FAIL:-0}" == "1" ]]; then
			echo "stub etckeeper commit failed" >&2
			exit 1
		fi
		if [[ "\${STUB_ETCKEEPER_PRE_COMMIT_FAIL:-0}" == "1" && ! -f "${STUBDIR}/etckeeper.precommitted" ]]; then
			echo "stub etckeeper pre-commit failed" >&2
			exit 1
		fi
		if [[ "\${STUB_ETCKEEPER_POST_COMMIT_FAIL:-0}" == "1" && -f "${STUBDIR}/etckeeper.precommitted" ]]; then
			echo "stub etckeeper post-commit failed" >&2
			exit 1
		fi
		{
			printf 'COMMIT\n'
			if [[ "\${args[0]:-}" == "--stdin" ]]; then
				cat
			else
				printf '%s\n' "\${args[*]:-}"
			fi
			printf 'END\n'
		} >> "${STUBDIR}/etckeeper.commits"
		: > "${STUBDIR}/etckeeper.precommitted"
		rm -f "${STUBDIR}/etckeeper.dirty"
		;;
	init)
		echo "stub etckeeper init is forbidden" >&2
		exit 1
		;;
	*)
		exit 0
		;;
esac
EOF
	chmod +x "${STUBDIR}/etckeeper"
}

teardown_stub() {
	rm -rf "${STUBDIR}"
}

init_stub_etckeeper() {
	mkdir -p "${STUBDIR}/etc/.git"
}

dirty_stub_etckeeper() {
	: > "${STUBDIR}/etckeeper.dirty"
}

run_runner() {
	NMSPRIME_AUTO_UPDATES_CONF="${CONF}" \
	NMSPRIME_AUTO_UPDATES_DNF_AUTOMATIC="${STUBDIR}/dnf-automatic" \
	NMSPRIME_AUTO_UPDATES_DNF="${STUBDIR}/dnf" \
	NMSPRIME_AUTO_UPDATES_UPGRADES="${NMSPRIME_AUTO_UPDATES_UPGRADES-${STUBDIR}/upgrades}" \
	NMSPRIME_AUTO_UPDATES_REBOOT="${STUBDIR}/reboot" \
	NMSPRIME_AUTO_UPDATES_NEEDRESTART="${STUBDIR}/needrestart" \
	NMSPRIME_AUTO_UPDATES_ETCKEEPER="${NMSPRIME_AUTO_UPDATES_ETCKEEPER:-${STUBDIR}/etckeeper}" \
	NMSPRIME_AUTO_UPDATES_ETC="${NMSPRIME_AUTO_UPDATES_ETC:-${STUBDIR}/etc}" \
	NMSPRIME_AUTO_UPDATES_STATE="${STUBDIR}/state" \
	NMSPRIME_AUTO_UPDATES_NOW="${NMSPRIME_AUTO_UPDATES_NOW:-2026-12-21 14:00}" \
	NMSPRIME_AUTO_UPDATES_BOOT_ID="${NMSPRIME_AUTO_UPDATES_BOOT_ID:-test-boot}" \
	STUB_DNF_AUTOMATIC_FAIL="${STUB_DNF_AUTOMATIC_FAIL:-0}" \
	STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL="${STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL:-0}" \
	STUB_DNF_UPGRADE_FAIL="${STUB_DNF_UPGRADE_FAIL:-0}" \
	STUB_DNF_REPOQUERY_FAIL="${STUB_DNF_REPOQUERY_FAIL:-0}" \
	STUB_OFFICIAL_UPDATES="${STUB_OFFICIAL_UPDATES:-0}" \
	STUB_ETCKEEPER_DIRTY_AFTER_UPDATE="${STUB_ETCKEEPER_DIRTY_AFTER_UPDATE:-0}" \
	STUB_ETCKEEPER_COMMIT_FAIL="${STUB_ETCKEEPER_COMMIT_FAIL:-0}" \
	STUB_ETCKEEPER_PRE_COMMIT_FAIL="${STUB_ETCKEEPER_PRE_COMMIT_FAIL:-0}" \
	STUB_ETCKEEPER_POST_COMMIT_FAIL="${STUB_ETCKEEPER_POST_COMMIT_FAIL:-0}" \
	STUB_NEEDRESTART_FAIL="${STUB_NEEDRESTART_FAIL:-0}" \
	STUB_NEEDRESTART_INSPECT_FAIL="${STUB_NEEDRESTART_INSPECT_FAIL:-0}" \
	STUB_NEEDRESTART_KSTA="${STUB_NEEDRESTART_KSTA:-1}" \
	STUB_NEEDRESTART_SVC="${STUB_NEEDRESTART_SVC:-}" \
	STUB_NEEDRESTART_SESS="${STUB_NEEDRESTART_SESS:-}" \
	"${RUNNER}"
}

run_runner_exec() {
	NMSPRIME_AUTO_UPDATES_CONF="${CONF}" \
	NMSPRIME_AUTO_UPDATES_DNF_AUTOMATIC="${STUBDIR}/dnf-automatic" \
	NMSPRIME_AUTO_UPDATES_DNF="${STUBDIR}/dnf" \
	NMSPRIME_AUTO_UPDATES_UPGRADES="${NMSPRIME_AUTO_UPDATES_UPGRADES-${STUBDIR}/upgrades}" \
	NMSPRIME_AUTO_UPDATES_REBOOT="${STUBDIR}/reboot" \
	NMSPRIME_AUTO_UPDATES_NEEDRESTART="${STUBDIR}/needrestart" \
	NMSPRIME_AUTO_UPDATES_ETCKEEPER="${NMSPRIME_AUTO_UPDATES_ETCKEEPER:-${STUBDIR}/etckeeper}" \
	NMSPRIME_AUTO_UPDATES_ETC="${NMSPRIME_AUTO_UPDATES_ETC:-${STUBDIR}/etc}" \
	NMSPRIME_AUTO_UPDATES_STATE="${STUBDIR}/state" \
	NMSPRIME_AUTO_UPDATES_NOW="${NMSPRIME_AUTO_UPDATES_NOW:-2026-12-21 14:00}" \
	NMSPRIME_AUTO_UPDATES_BOOT_ID="${NMSPRIME_AUTO_UPDATES_BOOT_ID:-test-boot}" \
	STUB_DNF_AUTOMATIC_FAIL="${STUB_DNF_AUTOMATIC_FAIL:-0}" \
	STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL="${STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL:-0}" \
	STUB_DNF_UPGRADE_FAIL="${STUB_DNF_UPGRADE_FAIL:-0}" \
	STUB_DNF_REPOQUERY_FAIL="${STUB_DNF_REPOQUERY_FAIL:-0}" \
	STUB_OFFICIAL_UPDATES="${STUB_OFFICIAL_UPDATES:-0}" \
	STUB_ETCKEEPER_DIRTY_AFTER_UPDATE="${STUB_ETCKEEPER_DIRTY_AFTER_UPDATE:-0}" \
	STUB_ETCKEEPER_COMMIT_FAIL="${STUB_ETCKEEPER_COMMIT_FAIL:-0}" \
	STUB_ETCKEEPER_PRE_COMMIT_FAIL="${STUB_ETCKEEPER_PRE_COMMIT_FAIL:-0}" \
	STUB_ETCKEEPER_POST_COMMIT_FAIL="${STUB_ETCKEEPER_POST_COMMIT_FAIL:-0}" \
	STUB_NEEDRESTART_FAIL="${STUB_NEEDRESTART_FAIL:-0}" \
	STUB_NEEDRESTART_INSPECT_FAIL="${STUB_NEEDRESTART_INSPECT_FAIL:-0}" \
	STUB_NEEDRESTART_KSTA="${STUB_NEEDRESTART_KSTA:-1}" \
	STUB_NEEDRESTART_SVC="${STUB_NEEDRESTART_SVC:-}" \
	STUB_NEEDRESTART_SESS="${STUB_NEEDRESTART_SESS:-}" \
	exec "${RUNNER}"
}

run_reboot_if_due() {
	NMSPRIME_AUTO_UPDATES_NOW="${NMSPRIME_AUTO_UPDATES_NOW:-2026-12-22 05:55}" \
	NMSPRIME_AUTO_UPDATES_CONF="${CONF}" \
	NMSPRIME_AUTO_UPDATES_DNF_AUTOMATIC="${STUBDIR}/dnf-automatic" \
	NMSPRIME_AUTO_UPDATES_DNF="${STUBDIR}/dnf" \
	NMSPRIME_AUTO_UPDATES_UPGRADES="${STUBDIR}/upgrades" \
	NMSPRIME_AUTO_UPDATES_REBOOT="${STUBDIR}/reboot" \
	NMSPRIME_AUTO_UPDATES_NEEDRESTART="${STUBDIR}/needrestart" \
	NMSPRIME_AUTO_UPDATES_STATE="${STUBDIR}/state" \
	NMSPRIME_AUTO_UPDATES_BOOT_ID="${NMSPRIME_AUTO_UPDATES_BOOT_ID:-test-boot}" \
	NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL="${NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL:-1}" \
	STUB_NEEDRESTART_FAIL="${STUB_NEEDRESTART_FAIL:-0}" \
	STUB_NEEDRESTART_INSPECT_FAIL="${STUB_NEEDRESTART_INSPECT_FAIL:-0}" \
	STUB_NEEDRESTART_KSTA="${STUB_NEEDRESTART_KSTA:-1}" \
	STUB_NEEDRESTART_SVC="${STUB_NEEDRESTART_SVC:-}" \
	STUB_NEEDRESTART_SESS="${STUB_NEEDRESTART_SESS:-}" \
	STUB_NEEDRESTART_CLEARS_ON_RESTART="${STUB_NEEDRESTART_CLEARS_ON_RESTART:-0}" \
	"${RUNNER}" --reboot-if-due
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
	grep -q -- '-r a' "${STUBDIR}/needrestart.log" \
		|| fail "no-op run did not restart stale services"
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

test_scan_reuses_installed_origin_query() {
	setup_stub
	cat > "${STUBDIR}/origins" << 'EOF'
prometheus|nmsprime-os
php|remi-modular
grafana|grafana
EOF
	cat > "${STUBDIR}/upgrades" << 'EOF'
prometheus|2.55.0|2.55.1|nmsprime-os|untagged
php|8.5.11|8.5.14|remi-modular|untagged
grafana|12.3.2|12.3.11|grafana|untagged
EOF
	run_runner >/dev/null
	local origin_queries
	origin_queries="$(wc -l < "${STUBDIR}/repoquery-installed.count" | tr -d ' ')"
	[[ "${origin_queries}" -le 2 ]] \
		|| fail "installed origin query ran ${origin_queries} times"
	grep -q 'prometheus' "${STUBDIR}/applied" && fail "nmsprime-os package was updated"
	grep -qx 'php-8.5.14' "${STUBDIR}/applied" || fail "allowed untagged patch was not applied"
	grep -qx 'grafana-12.3.11' "${STUBDIR}/applied" || fail "allowed untagged patch was not applied"
	pass "scan reuses the installed origin query"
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
if printf '%s\n' "\$*" | grep -q -- '--no-installupdates'; then
	exit 0
fi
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
	grep -- '-r a' "${STUBDIR}/needrestart.log" | grep -q -- '-b' \
		&& fail "needrestart batch mode lists services without restarting them"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "successful service restart scheduled a reboot"
	pass "successful service restart leaves the VM running"
	teardown_stub
}

test_automatic_restart_is_retried_once() {
	setup_stub
	run_runner >/dev/null
	local restart_attempts
	restart_attempts="$(grep -- '-r a' "${STUBDIR}/needrestart.log" | grep -vc -- '-b' || true)"
	[[ "${restart_attempts}" -eq 2 ]] \
		|| fail "automatic needrestart ran ${restart_attempts} times, expected 2"
	pass "automatic service restart is retried once"
	teardown_stub
}

test_newer_kernel_during_day_schedules_night_reboot() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_KSTA=3 run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "newer kernel rebooted immediately during the day"
	printf '%s\n' "$output" | grep -Eqi '05:50|reboot' \
		|| fail "newer kernel did not schedule the night reboot"
	pass "newer kernel during the day schedules the night reboot"
	teardown_stub
}

test_newer_kernel_in_window_reboots() {
	setup_stub
	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "newer kernel did not reboot in the 05:50-06:10 window"
	pass "newer kernel reboots in the 05:50-06:10 Europe/Berlin window"
	teardown_stub
}

test_needrestart_exit_zero_does_not_hide_leftover_service() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_SVC='NetworkManager.service' run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "leftover stale service rebooted immediately during the day"
	printf '%s\n' "$output" | grep -Eqi '05:50|reboot' \
		|| fail "needrestart exit 0 hid a leftover stale service"
	pass "needrestart exit 0 does not hide a leftover stale service"
	teardown_stub
}

test_failed_restart_inspection_schedules_night_reboot() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_INSPECT_FAIL=1 run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed restart inspection rebooted immediately during the day"
	printf '%s\n' "$output" | grep -Eqi '05:50|reboot' \
		|| fail "failed restart inspection did not schedule the night reboot"
	pass "failed restart inspection schedules the night reboot"
	teardown_stub
}

test_needrestart_failure_without_leftover_service_does_not_reboot() {
	setup_stub
	local output status
	set +e
	output="$(STUB_NEEDRESTART_FAIL=1 run_runner)"
	status=$?
	set -e
	[[ "$status" -eq 0 ]] || fail "needrestart failure without leftover service exited ${status}"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "needrestart failure without leftover service rebooted the VM"
	printf '%s\n' "$output" | grep -Eqi 'reboot scheduled|05:50' \
		&& fail "needrestart exit code scheduled a reboot without a leftover stale service"
	pass "needrestart failure without leftover service does not schedule a reboot"
	teardown_stub
}

test_skipped_system_service_schedules_night_reboot() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_SVC=$'NetworkManager.service\ndbus.service' run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "skipped system service rebooted immediately during the day"
	printf '%s\n' "$output" | grep -Eqi '05:50|reboot' \
		|| fail "skipped system service did not schedule the night reboot"
	pass "skipped stale system service schedules the night reboot"
	teardown_stub
}

test_stale_getty_or_session_does_not_schedule_reboot() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_SVC=$'getty@tty1.service\nuser@0.service' STUB_NEEDRESTART_SESS='root @ pts/0' run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "stale getty or user session rebooted the VM"
	printf '%s\n' "$output" | grep -Eqi 'reboot scheduled|05:50' \
		&& fail "stale getty or user session scheduled a reboot"
	pass "stale getty or user session does not schedule a reboot"
	teardown_stub
}

test_stale_auto_update_service_does_not_schedule_reboot() {
	setup_stub
	local output
	output="$(STUB_NEEDRESTART_SVC=$'nmsprime-auto-updates.service\nnmsprime-auto-updates-reboot.service' run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "stale auto-update service rebooted the VM"
	printf '%s\n' "$output" | grep -Eqi 'reboot scheduled|05:50' \
		&& fail "stale auto-update service scheduled a reboot"
	pass "stale auto-update service does not schedule a reboot"
	teardown_stub
}

test_missed_reboot_window_waits_until_next_night() {
	setup_stub
	local output
	output="$(NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 10:00" STUB_NEEDRESTART_KSTA=3 run_runner)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "missed reboot window rebooted immediately"
	printf '%s\n' "$output" | grep -Eqi '05:50|next' \
		|| fail "missed reboot window did not wait until the next 05:50 window"
	pass "missed reboot window waits until the next 05:50 window"
	teardown_stub
}

test_failed_update_skips_reboot_even_if_kernel_is_newer() {
	setup_stub
	local status
	set +e
	STUB_DNF_AUTOMATIC_FAIL=1 STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	status=$?
	set -e
	[[ "$status" -ne 0 ]] || fail "failed update exited 0"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed update rebooted the VM"
	[[ ! -f "${STUBDIR}/state/reboot-required" ]] || fail "failed update scheduled a reboot"
	pass "failed update skips the reboot"
	teardown_stub
}

test_scheduled_reboot_survives_a_later_clean_run() {
	setup_stub
	STUB_NEEDRESTART_SVC='NetworkManager.service' run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "leftover stale service did not record the night reboot"
	STUB_NEEDRESTART_SVC= run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "later clean run cancelled the scheduled night reboot"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "later daytime run rebooted immediately"
	pass "scheduled night reboot survives a later clean daytime run"
	teardown_stub
}

test_reboot_if_due_reboots_in_window_without_updating() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ ! -f "${REBOOT_LOG}" ]] || fail "daytime kernel run rebooted immediately"
	: > "${STUBDIR}/order"
	rm -f "${STUB_LOG}.args" "${STUB_LOG}.conf"
	STUB_NEEDRESTART_KSTA=3 run_reboot_if_due >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "due night reboot did not run in the window"
	[[ ! -f "${STUB_LOG}.args" ]] || fail "night reboot path applied official updates"
	grep -q 'upgrade' "${STUBDIR}/order" && fail "night reboot path applied helper updates"
	pass "night reboot path reboots in the window without applying updates"
	teardown_stub
}

test_reboot_if_due_retries_automatic_restart_once() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	: > "${STUBDIR}/needrestart.log"
	run_reboot_if_due >/dev/null
	local restart_attempts
	restart_attempts="$(grep -- '-r a' "${STUBDIR}/needrestart.log" | grep -vc -- '-b' || true)"
	[[ "${restart_attempts}" -eq 1 ]] \
		|| fail "05:50 path ran automatic needrestart ${restart_attempts} times, expected 1"
	pass "05:50 path retries automatic needrestart once"
	teardown_stub
}

test_reboot_if_due_cancels_when_retry_clears_stale_service() {
	setup_stub
	STUB_NEEDRESTART_SVC='NetworkManager.service' run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "leftover stale service did not record the night reboot"
	STUB_NEEDRESTART_SVC='NetworkManager.service' \
		STUB_NEEDRESTART_CLEARS_ON_RESTART=1 \
		run_reboot_if_due >/dev/null
	[[ ! -f "${REBOOT_LOG}" ]] || fail "05:50 retry that cleared the stale service still rebooted"
	[[ ! -f "${STUBDIR}/state/reboot-required" ]] || fail "cleared stale service left the night reboot scheduled"
	pass "05:50 retry cancels the reboot when stale services clear"
	teardown_stub
}

test_reboot_if_due_reboots_when_stale_service_remains() {
	setup_stub
	STUB_NEEDRESTART_SVC='NetworkManager.service' run_runner >/dev/null
	STUB_NEEDRESTART_SVC='NetworkManager.service' run_reboot_if_due >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "leftover stale service did not reboot in the 05:50 window"
	pass "05:50 path reboots when a stale system service remains"
	teardown_stub
}

test_reboot_if_due_ignores_stale_getty_or_session() {
	setup_stub
	STUB_NEEDRESTART_SVC=$'getty@tty1.service\nuser@0.service' run_runner >/dev/null
	STUB_NEEDRESTART_SVC=$'getty@tty1.service\nuser@0.service' run_reboot_if_due >/dev/null
	[[ ! -f "${REBOOT_LOG}" ]] || fail "stale getty or user session rebooted the VM at 05:50"
	pass "05:50 path ignores a stale getty or user session"
	teardown_stub
}

test_reboot_if_due_ignores_stale_auto_update_service() {
	setup_stub
	STUB_NEEDRESTART_SVC=$'nmsprime-auto-updates.service\nnmsprime-auto-updates-reboot.service' run_reboot_if_due >/dev/null
	[[ ! -f "${REBOOT_LOG}" ]] || fail "stale auto-update service rebooted the VM at 05:50"
	pass "05:50 path ignores a stale auto-update service"
	teardown_stub
}

test_reboot_if_due_missed_window_waits_until_next_night() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	local output
	output="$(NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 10:00" STUB_NEEDRESTART_KSTA=3 run_reboot_if_due)"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "missed 05:50 window rebooted immediately"
	printf '%s\n' "$output" | grep -Eqi '05:50|next' \
		|| fail "missed 05:50 window did not wait until the next night"
	pass "missed 05:50 window waits until the next night"
	teardown_stub
}

test_reboot_if_due_inspect_failure_does_not_reboot_when_nothing_is_due() {
	setup_stub
	STUB_NEEDRESTART_INSPECT_FAIL=1 run_reboot_if_due >/dev/null
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed 05:50 inspection rebooted a VM with nothing scheduled"
	[[ ! -f "${STUBDIR}/state/reboot-required" ]] || fail "failed 05:50 inspection scheduled a reboot with nothing leftover"
	pass "failed 05:50 inspection does not reboot when nothing is due"
	teardown_stub
}

test_reboot_if_due_reboots_when_retry_clears_service_but_kernel_is_newer() {
	setup_stub
	STUB_NEEDRESTART_SVC='NetworkManager.service' STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "newer kernel did not record the night reboot"
	STUB_NEEDRESTART_SVC='NetworkManager.service' \
		STUB_NEEDRESTART_KSTA=3 \
		STUB_NEEDRESTART_CLEARS_ON_RESTART=1 \
		run_reboot_if_due >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "cleared stale service cancelled the reboot while a newer kernel was installed"
	pass "05:50 retry still reboots when a newer kernel remains after stale services clear"
	teardown_stub
}

test_reboot_if_due_inspect_failure_reboots_when_already_scheduled() {
	setup_stub
	STUB_NEEDRESTART_SVC='NetworkManager.service' run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "leftover stale service did not record the night reboot"
	STUB_NEEDRESTART_INSPECT_FAIL=1 run_reboot_if_due >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "failed 05:50 inspection skipped a scheduled night reboot"
	pass "failed 05:50 inspection still reboots when a night reboot was already scheduled"
	teardown_stub
}

test_real_update_commits_dirty_etc_before_install() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	STUB_OFFICIAL_UPDATES=1 run_runner >/dev/null
	[[ -f "${STUBDIR}/etckeeper.commits" ]] || fail "dirty /etc was not committed before security updates"
	grep -q 'saving uncommitted changes in /etc before installing security updates' "${STUBDIR}/etckeeper.commits" \
		|| fail "pre-update commit did not use the speaking auto-update message"
	pass "real update commits dirty /etc before installing security updates"
	teardown_stub
}

test_noop_run_skips_etckeeper_commits() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	run_runner >/dev/null
	[[ ! -f "${STUBDIR}/etckeeper.commits" ]] || fail "no-op run committed /etc"
	pass "no-op run skips etckeeper commits"
	teardown_stub
}

test_successful_update_commits_dirty_etc_with_package_changes() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	STUB_OFFICIAL_UPDATES=1 STUB_ETCKEEPER_DIRTY_AFTER_UPDATE=1 run_runner >/dev/null
	[[ -f "${STUBDIR}/etckeeper.commits" ]] || fail "successful update did not commit /etc"
	grep -q 'committing changes in /etc after installing security updates' "${STUBDIR}/etckeeper.commits" \
		|| fail "post-update commit did not use the speaking auto-update message"
	grep -q 'Package changes:' "${STUBDIR}/etckeeper.commits" \
		|| fail "post-update commit did not list package changes"
	grep -q -- '-0:openssl-3.0.7-27.el9_4.x86_64' "${STUBDIR}/etckeeper.commits" \
		|| fail "post-update commit did not list the old RPM package token"
	grep -q -- '+0:openssl-3.0.7-28.el9_4.x86_64' "${STUBDIR}/etckeeper.commits" \
		|| fail "post-update commit did not list the new RPM package token"
	pass "successful update commits dirty /etc with RPM package changes"
	teardown_stub
}

test_clean_etc_skips_post_update_commit() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	STUB_OFFICIAL_UPDATES=1 run_runner >/dev/null
	grep -q 'saving uncommitted changes in /etc before installing security updates' "${STUBDIR}/etckeeper.commits" \
		|| fail "dirty /etc was not committed before the update"
	grep -q 'committing changes in /etc after installing security updates' "${STUBDIR}/etckeeper.commits" \
		&& fail "clean /etc still got a post-update commit"
	pass "post-update commit is skipped when /etc stayed clean"
	teardown_stub
}

test_missing_etckeeper_still_installs_updates() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	local output
	output="$(STUB_OFFICIAL_UPDATES=1 NMSPRIME_AUTO_UPDATES_ETCKEEPER="${STUBDIR}/missing-etckeeper" run_runner)"
	[[ -f "${STUB_LOG}.conf" ]] || fail "missing etckeeper blocked official security updates"
	printf '%s\n' "$output" | grep -qi 'etckeeper' \
		|| fail "missing etckeeper was not logged"
	[[ ! -f "${STUBDIR}/etckeeper.commits" ]] || fail "missing etckeeper still committed /etc"
	pass "missing etckeeper is logged and security updates continue"
	teardown_stub
}

test_uninitialized_etckeeper_is_not_initialized() {
	setup_stub
	dirty_stub_etckeeper
	local output
	output="$(STUB_OFFICIAL_UPDATES=1 run_runner)"
	[[ -f "${STUB_LOG}.conf" ]] || fail "uninitialized etckeeper blocked official security updates"
	printf '%s\n' "$output" | grep -qi 'etckeeper' \
		|| fail "uninitialized etckeeper was not logged"
	[[ ! -d "${STUBDIR}/etc/.git" ]] || fail "uninitialized /etc was initialized"
	grep -q 'init' "${STUBDIR}/etckeeper.log" && fail "etckeeper init was run"
	[[ ! -f "${STUBDIR}/etckeeper.commits" ]] || fail "uninitialized etckeeper committed /etc"
	pass "uninitialized etckeeper is logged and /etc is left uninitialized"
	teardown_stub
}

test_failed_pre_commit_still_installs_updates() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	local output
	output="$(STUB_OFFICIAL_UPDATES=1 STUB_ETCKEEPER_PRE_COMMIT_FAIL=1 run_runner)"
	[[ -f "${STUB_LOG}.conf" ]] || fail "failed pre-update commit blocked official security updates"
	printf '%s\n' "$output" | grep -qi 'fail' \
		|| fail "failed pre-update commit was not logged"
	pass "failed pre-update commit still installs security updates"
	teardown_stub
}

test_failed_post_commit_still_restarts_services() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	local output
	output="$(STUB_OFFICIAL_UPDATES=1 STUB_ETCKEEPER_DIRTY_AFTER_UPDATE=1 STUB_ETCKEEPER_POST_COMMIT_FAIL=1 run_runner)"
	grep -q -- '-r a' "${STUBDIR}/needrestart.log" \
		|| fail "failed post-update commit skipped service restarts"
	printf '%s\n' "$output" | grep -qi 'fail' \
		|| fail "failed post-update commit was not logged"
	pass "failed post-update commit still restarts services"
	teardown_stub
}

test_failed_untagged_preflight_skips_etckeeper_commits() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	local output status
	set +e
	output="$(NMSPRIME_AUTO_UPDATES_UPGRADES= STUB_DNF_REPOQUERY_FAIL=1 run_runner)"
	status=$?
	set -e
	[[ "$status" -ne 0 ]] || fail "failed untagged preflight exited 0"
	printf '%s\n' "$output" | grep -qi 'retry' || fail "failed untagged preflight did not say it would retry"
	[[ ! -f "${STUB_LOG}.conf" ]] || fail "failed untagged preflight still applied official updates"
	[[ ! -f "${STUBDIR}/etckeeper.commits" ]] || fail "failed untagged preflight committed /etc"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed untagged preflight rebooted the VM"
	pass "failed untagged preflight skips etckeeper commits and retries later"
	teardown_stub
}

test_failed_preflight_skips_etckeeper_commits() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	local output status
	set +e
	output="$(STUB_OFFICIAL_UPDATES=1 STUB_DNF_AUTOMATIC_PREFLIGHT_FAIL=1 run_runner)"
	status=$?
	set -e
	[[ "$status" -ne 0 ]] || fail "failed preflight exited 0"
	printf '%s\n' "$output" | grep -qi 'retry' || fail "failed preflight did not say it would retry"
	[[ ! -f "${STUB_LOG}.conf" ]] || fail "failed preflight still applied official updates"
	[[ ! -f "${STUBDIR}/etckeeper.commits" ]] || fail "failed preflight committed /etc"
	[[ ! -f "${REBOOT_LOG}" ]] || fail "failed preflight rebooted the VM"
	pass "failed preflight skips etckeeper commits and retries later"
	teardown_stub
}

test_partial_update_still_commits_changed_packages() {
	setup_stub
	init_stub_etckeeper
	dirty_stub_etckeeper
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	local status
	set +e
	STUB_OFFICIAL_UPDATES=1 STUB_ETCKEEPER_DIRTY_AFTER_UPDATE=1 STUB_DNF_UPGRADE_FAIL=1 run_runner >/dev/null
	status=$?
	set -e
	[[ "$status" -ne 0 ]] || fail "failed untagged patch step exited 0"
	grep -q 'committing changes in /etc after installing security updates' "${STUBDIR}/etckeeper.commits" \
		|| fail "partial update did not save /etc history for packages that changed"
	pass "partial update still commits changed packages and retries later"
	teardown_stub
}

wait_for_file() {
	local path="$1"
	local i
	for i in $(seq 1 50); do
		[[ -f "${path}" ]] && return 0
		sleep 0.1
	done
	return 1
}

hold_stub_update() {
	cat > "${STUBDIR}/dnf-automatic" << EOF
#!/bin/bash
set -euo pipefail
if printf '%s\n' "\$*" | grep -q -- '--no-installupdates'; then
	exit 0
fi
: > "${STUBDIR}/update.started"
while [[ ! -f "${STUBDIR}/update.release" ]]; do
	sleep 0.05
done
exit 0
EOF
	chmod +x "${STUBDIR}/dnf-automatic"
}

stop_background_runs() {
	local pid
	for pid in "$@"; do
		[[ -n "${pid}" ]] || continue
		kill "${pid}" 2>/dev/null || true
		wait "${pid}" 2>/dev/null || true
	done
}

wait_for_pid_exit() {
	local pid="$1"
	local i
	for i in $(seq 1 50); do
		if ! kill -0 "${pid}" 2>/dev/null; then
			wait "${pid}" 2>/dev/null || true
			return 0
		fi
		sleep 0.1
	done
	return 1
}

test_night_reboot_does_not_start_while_update_is_active() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "newer kernel did not record the night reboot"
	hold_stub_update

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		STUB_NEEDRESTART_KSTA=3 \
		run_runner_exec >"${STUBDIR}/update.out" 2>&1 &
	local update_pid=$!
	wait_for_file "${STUBDIR}/update.started" || {
		stop_background_runs "${update_pid}"
		fail "late update run did not start"
	}

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL=0.1 \
		STUB_NEEDRESTART_KSTA=3 \
		run_reboot_if_due >"${STUBDIR}/reboot.out" 2>&1 &
	local reboot_pid=$!

	sleep 0.4
	if [[ -f "${REBOOT_LOG}" ]]; then
		: > "${STUBDIR}/update.release"
		stop_background_runs "${update_pid}" "${reboot_pid}"
		fail "night reboot started while an update run was active"
	fi
	if ! kill -0 "${update_pid}" 2>/dev/null; then
		stop_background_runs "${reboot_pid}"
		fail "update run exited before the wait could be observed"
	fi

	: > "${STUBDIR}/update.release"
	wait "${update_pid}" || true
	wait "${reboot_pid}" || true
	pass "night reboot does not start while an update run is active"
	teardown_stub
}

test_night_reboot_can_run_in_the_same_window_after_update() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "newer kernel did not record the night reboot"
	hold_stub_update

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		STUB_NEEDRESTART_KSTA=3 \
		run_runner_exec >"${STUBDIR}/update.out" 2>&1 &
	local update_pid=$!
	wait_for_file "${STUBDIR}/update.started" || {
		stop_background_runs "${update_pid}"
		fail "update run did not start"
	}

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL=0.1 \
		STUB_NEEDRESTART_KSTA=3 \
		run_reboot_if_due >"${STUBDIR}/reboot.out" 2>&1 &
	local reboot_pid=$!

	sleep 0.4
	if [[ -f "${REBOOT_LOG}" ]]; then
		: > "${STUBDIR}/update.release"
		stop_background_runs "${update_pid}" "${reboot_pid}"
		fail "night reboot started while an update run was active"
	fi

	: > "${STUBDIR}/update.release"
	wait "${update_pid}" || true
	wait "${reboot_pid}" || true
	[[ -f "${REBOOT_LOG}" ]] || fail "still-needed reboot did not run after the update finished inside 05:50-06:10"
	pass "still-needed reboot can run in the same window after the update finishes"
	teardown_stub
}

test_night_reboot_skips_to_next_night_when_window_ends_during_update() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "newer kernel did not record the night reboot"
	hold_stub_update
	printf '%s\n' "2026-12-22 05:55" > "${STUBDIR}/now"

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		STUB_NEEDRESTART_KSTA=3 \
		run_runner_exec >"${STUBDIR}/update.out" 2>&1 &
	local update_pid=$!
	wait_for_file "${STUBDIR}/update.started" || {
		stop_background_runs "${update_pid}"
		fail "update run did not start"
	}

	NMSPRIME_AUTO_UPDATES_NOW="${STUBDIR}/now" \
		NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL=0.1 \
		STUB_NEEDRESTART_KSTA=3 \
		run_reboot_if_due >"${STUBDIR}/reboot.out" 2>&1 &
	local reboot_pid=$!

	sleep 0.4
	if [[ -f "${REBOOT_LOG}" ]]; then
		: > "${STUBDIR}/update.release"
		stop_background_runs "${update_pid}" "${reboot_pid}"
		fail "night reboot started while an update run was active"
	fi

	printf '%s\n' "2026-12-22 06:11" > "${STUBDIR}/now"
	if ! wait_for_pid_exit "${reboot_pid}"; then
		: > "${STUBDIR}/update.release"
		stop_background_runs "${update_pid}" "${reboot_pid}"
		fail "night reboot kept waiting after the 05:50-06:10 window ended"
	fi
	if ! kill -0 "${update_pid}" 2>/dev/null; then
		fail "update run exited before the window-end wait could be observed"
	fi
	[[ ! -f "${REBOOT_LOG}" ]] || fail "window that ended during an update rebooted later in the morning"
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "window that ended during an update cancelled the scheduled night reboot"
	grep -Eqi '05:50|next' "${STUBDIR}/reboot.out" \
		|| fail "window that ended during an update did not wait until the next 05:50"

	: > "${STUBDIR}/update.release"
	wait "${update_pid}" || true
	pass "window that ends during an update waits until the next 05:50"
	teardown_stub
}

test_crashed_update_releases_lock_and_does_not_block_reboot() {
	setup_stub
	STUB_NEEDRESTART_KSTA=3 run_runner >/dev/null
	[[ -f "${STUBDIR}/state/reboot-required" ]] || fail "newer kernel did not record the night reboot"
	hold_stub_update

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		STUB_NEEDRESTART_KSTA=3 \
		run_runner_exec >"${STUBDIR}/update.out" 2>&1 &
	local update_pid=$!
	wait_for_file "${STUBDIR}/update.started" || {
		stop_background_runs "${update_pid}"
		fail "update run did not start"
	}

	NMSPRIME_AUTO_UPDATES_NOW="2026-12-22 05:55" \
		NMSPRIME_AUTO_UPDATES_WAIT_INTERVAL=0.1 \
		STUB_NEEDRESTART_KSTA=3 \
		run_reboot_if_due >"${STUBDIR}/reboot.out" 2>&1 &
	local reboot_pid=$!

	sleep 0.4
	if [[ -f "${REBOOT_LOG}" ]]; then
		: > "${STUBDIR}/update.release"
		stop_background_runs "${update_pid}" "${reboot_pid}"
		fail "night reboot started while an update run was active"
	fi

	kill -KILL "${update_pid}" 2>/dev/null || true
	wait "${update_pid}" 2>/dev/null || true

	if ! wait_for_pid_exit "${reboot_pid}"; then
		pkill -KILL -f "${STUBDIR}/dnf-automatic" 2>/dev/null || true
		stop_background_runs "${reboot_pid}"
		fail "crashed update left the night reboot waiting on a leftover lock"
	fi
	[[ -f "${REBOOT_LOG}" ]] || fail "crashed update blocked a still-needed reboot in the same window"

	pkill -KILL -f "${STUBDIR}/dnf-automatic" 2>/dev/null || true
	rm -f "${REBOOT_LOG}"
	STUB_NEEDRESTART_KSTA=3 run_reboot_if_due >/dev/null
	[[ -f "${REBOOT_LOG}" ]] || fail "leftover lock file from a dead update blocked a later night reboot"
	pass "crashed update releases its lock and does not block later nights"
	teardown_stub
}

test_auto_update_disables_etckeeper_plugin_for_its_own_package_work() {
	setup_stub
	init_stub_etckeeper
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	STUB_OFFICIAL_UPDATES=1 run_runner >/dev/null
	[[ -f "${STUB_LOG}.preflight.conf" ]] || fail "official preflight did not run"
	grep -Eq '^plugins[[:space:]]*=[[:space:]]*0$' "${STUB_LOG}.preflight.conf" \
		|| fail "official preflight did not disable dnf plugins"
	grep -Eq '^plugins[[:space:]]*=[[:space:]]*0$' "${STUB_LOG}.conf" \
		|| fail "official apply did not disable dnf plugins"
	grep -q -- '--disableplugin=etckeeper' "${STUBDIR}/order" \
		|| fail "untagged upgrade did not disable the etckeeper plugin"
	pass "this policy disables etckeeper plugin hooks on its own package operations"
	teardown_stub
}

test_auto_update_disables_needrestart_plugin_for_its_own_package_work() {
	setup_stub
	cat > "${STUBDIR}/upgrades" << 'EOF'
php|8.5.11|8.5.14|remi-modular|untagged
EOF
	STUB_OFFICIAL_UPDATES=1 run_runner >/dev/null
	grep -Eq '^plugins[[:space:]]*=[[:space:]]*0$' "${STUB_LOG}.preflight.conf" \
		|| fail "official preflight did not disable dnf plugins"
	grep -Eq '^plugins[[:space:]]*=[[:space:]]*0$' "${STUB_LOG}.conf" \
		|| fail "official apply did not disable dnf plugins"
	grep -E 'dnf .*upgrade' "${STUBDIR}/order" | grep -q -- '--disableplugin=.*needrestart' \
		|| fail "untagged upgrade did not disable the needrestart plugin"
	pass "this policy disables needrestart plugin hooks on its own package operations"
	teardown_stub
}

test_official_security_updates_are_applied
test_nmsprime_packages_are_not_updated
test_noop_run_exits_cleanly
test_failed_update_is_logged_and_retried_later
test_run_is_logged
test_untagged_same_major_minor_patches_are_applied
test_major_or_minor_jumps_are_skipped
test_scan_reuses_installed_origin_query
test_helper_leaves_nmsprime_packages_untouched
test_official_and_helper_updates_do_not_overlap
test_successful_restart_does_not_reboot
test_automatic_restart_is_retried_once
test_newer_kernel_during_day_schedules_night_reboot
test_newer_kernel_in_window_reboots
test_needrestart_exit_zero_does_not_hide_leftover_service
test_failed_restart_inspection_schedules_night_reboot
test_needrestart_failure_without_leftover_service_does_not_reboot
test_skipped_system_service_schedules_night_reboot
test_stale_getty_or_session_does_not_schedule_reboot
test_stale_auto_update_service_does_not_schedule_reboot
test_missed_reboot_window_waits_until_next_night
test_failed_update_skips_reboot_even_if_kernel_is_newer
test_scheduled_reboot_survives_a_later_clean_run
test_reboot_if_due_reboots_in_window_without_updating
test_reboot_if_due_retries_automatic_restart_once
test_reboot_if_due_cancels_when_retry_clears_stale_service
test_reboot_if_due_reboots_when_stale_service_remains
test_reboot_if_due_reboots_when_retry_clears_service_but_kernel_is_newer
test_reboot_if_due_ignores_stale_getty_or_session
test_reboot_if_due_ignores_stale_auto_update_service
test_reboot_if_due_missed_window_waits_until_next_night
test_reboot_if_due_inspect_failure_does_not_reboot_when_nothing_is_due
test_reboot_if_due_inspect_failure_reboots_when_already_scheduled
test_real_update_commits_dirty_etc_before_install
test_noop_run_skips_etckeeper_commits
test_successful_update_commits_dirty_etc_with_package_changes
test_clean_etc_skips_post_update_commit
test_missing_etckeeper_still_installs_updates
test_uninitialized_etckeeper_is_not_initialized
test_failed_pre_commit_still_installs_updates
test_failed_post_commit_still_restarts_services
test_failed_preflight_skips_etckeeper_commits
test_failed_untagged_preflight_skips_etckeeper_commits
test_partial_update_still_commits_changed_packages
test_auto_update_disables_etckeeper_plugin_for_its_own_package_work
test_auto_update_disables_needrestart_plugin_for_its_own_package_work
test_night_reboot_does_not_start_while_update_is_active
test_night_reboot_can_run_in_the_same_window_after_update
test_night_reboot_skips_to_next_night_when_window_ends_during_update
test_crashed_update_releases_lock_and_does_not_block_reboot
