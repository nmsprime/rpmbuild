Name: nmsprime-auto-updates
Version: 0.1.0
Release: 7
Summary: Automatic security and untagged patch updates for NMS Prime Rocky 9 VMs

Group: Applications/Communications
License: Custom
BuildArch: noarch
URL: https://www.nmsprime.com
Source0: nmsprime-auto-updates
Requires: dnf
Requires: dnf-automatic
Requires: python3
Requires: needrestart
Requires: systemd

%description
Installs tagged security updates and same-line untagged patches on a
two-hour timer. Installing this package enables the policy immediately.

%prep
rm -rf %{name}
cp -a %{SOURCE0} %{name}

%install
cd %{name}
install -Dm755 nmsprime-auto-updates %{buildroot}%{_libexecdir}/nmsprime-auto-updates
install -Dm644 automatic.conf %{buildroot}%{_sysconfdir}/nmsprime-auto-updates/automatic.conf
install -Dm644 nmsprime-auto-updates.service %{buildroot}%{_unitdir}/nmsprime-auto-updates.service
install -Dm644 nmsprime-auto-updates.timer %{buildroot}%{_unitdir}/nmsprime-auto-updates.timer
install -Dm644 nmsprime-auto-updates-reboot.service %{buildroot}%{_unitdir}/nmsprime-auto-updates-reboot.service
install -Dm644 nmsprime-auto-updates-reboot.timer %{buildroot}%{_unitdir}/nmsprime-auto-updates-reboot.timer
install -Dm644 needrestart.conf %{buildroot}%{_sysconfdir}/needrestart/conf.d/nmsprime-auto-updates.conf
install -Dm644 needrestart-blacklist.conf %{buildroot}%{_sysconfdir}/needrestart/conf.d/nmsprime-auto-updates-blacklist.conf
install -d %{buildroot}%{_sharedstatedir}/nmsprime-auto-updates

%post
systemctl daemon-reload >/dev/null 2>&1 || :
systemctl disable --now dnf-automatic.timer dnf-automatic-install.timer dnf-automatic-download.timer dnf-automatic-notifyonly.timer >/dev/null 2>&1 || :
systemctl enable --now nmsprime-auto-updates.timer nmsprime-auto-updates-reboot.timer >/dev/null 2>&1 || :

%preun
if [ $1 -eq 0 ]; then
	systemctl disable --now nmsprime-auto-updates.timer nmsprime-auto-updates-reboot.timer >/dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload >/dev/null 2>&1 || :

%files
%{_libexecdir}/nmsprime-auto-updates
%config(noreplace) %{_sysconfdir}/nmsprime-auto-updates/automatic.conf
%{_unitdir}/nmsprime-auto-updates.service
%{_unitdir}/nmsprime-auto-updates.timer
%{_unitdir}/nmsprime-auto-updates-reboot.service
%{_unitdir}/nmsprime-auto-updates-reboot.timer
%dir %{_sharedstatedir}/nmsprime-auto-updates
%config(noreplace) %{_sysconfdir}/needrestart/conf.d/nmsprime-auto-updates.conf
%config(noreplace) %{_sysconfdir}/needrestart/conf.d/nmsprime-auto-updates-blacklist.conf

%changelog
* Tue Dec 22 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-7
- Cache installed origins, repo kinds, and RPM versions during the untagged scan

* Tue Dec 22 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-6
- Keep needrestart from restarting the auto-update run itself

* Tue Dec 22 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-5
- Ship runtime fixes: odd-hour updates, leftover-service reboot, 05:50 retry, update-lock wait, and etckeeper commits

* Mon Dec 21 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-4
- Reboot at night when a kernel update or skipped restart still requires it

* Mon Dec 21 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-3
- Restart affected services automatically after updates

* Mon Dec 21 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-2
- Apply same-major.minor patches from untagged repos

* Mon Dec 21 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 0.1.0-1
- Initial RPM release
