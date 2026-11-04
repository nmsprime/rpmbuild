%define __python3 python3.12
%define __python3_binary /usr/bin/%{__python3}
%define __psql_version 16
%define __psql_binary /usr/pgsql-%{__psql_version}/bin/psql

Name: netbox
Version: 4.7.4
Release: 1
Summary: The premier source of truth powering network automation.

Group: Applications/Communications
License: Apache2
URL: https://netbox.dev
Source: https://github.com/%{name}-community/%{name}/archive/refs/tags/v%{version}.tar.gz
Source2: netbox.logrotate
Source3: netbox.logfile

Requires: gcc libxml2-devel libxslt-devel libffi-devel libpq5-devel openssl-devel postgresql%{__psql_version}-server postgresql%{__psql_version}-contrib redhat-rpm-config redis pwgen %{__python3} %{__python3}-pip %{__python3}-devel

%description
NetBox is the source of truth for everything on your network, from physical
components like power systems and cabling to virtual assets like IP addresses
and VLANs. Network automation and monitoring tools draw from this authoritative
plan to push out configurations and monitor changes across the enterprise.

%prep
%autosetup
cp %{name}/%{name}/configuration_example.py %{name}/%{name}/configuration.py
cp contrib/gunicorn.py .

sed -e "s/^ALLOWED_HOSTS = \[\]$/ALLOWED_HOSTS = \['*'\]/" \
    -e "s/^BASE_PATH = ''$/BASE_PATH = 'netbox\/'/" \
    -e "s/'USER': '',/'USER': 'netbox',/" \
    -e 's/^CORS_ORIGIN_ALLOW_ALL = False$/CORS_ORIGIN_ALLOW_ALL = True/' \
    -e 's/^REMOTE_AUTH_ENABLED = False$/REMOTE_AUTH_ENABLED = True/' \
    -e 's#^LOGGING = {}$#LOGGING = {\
     "version": 1,\
     "disable_existing_loggers": False,\
     "formatters": {\
         "normal": {\
             "format": "%\(asctime\)s %\(name\)s %\(levelname\)s: %\(message\)s"\
         },\
     },\
     "handlers": {\
         "file": {\
             "level": "DEBUG",\
             "class": "logging.handlers.WatchedFileHandler",\
             "filename": "/var/log/netbox/netbox.log",\
             "formatter": "normal",\
         },\
     },\
     "loggers": {\
         "django": {\
             "handlers": ["file"],\
             "level": "WARNING",\
         },\
         "netbox": {\
             "handlers": ["file"],\
             "level": "WARNING",\
         },\
     },\
}#' \
    -i %{name}/%{name}/configuration.py

# needed to accept the autologin cookie in the NMSPrime <iframe>
sed -e "s/# header.map = .*/header_map = 'dangerous'/" -i gunicorn.py

cat << EOF >> %{name}/%{name}/configuration.py

# NMS PRIME settings:

# To prevent
# Forbidden (403) – CSRF verification failed. Request aborted
# add here where your NetBox installation is reachable at
CSRF_TRUSTED_ORIGINS = [
    'https://localhost:8080',
    'https://127.0.0.1:8080',
    # https://example.com:8080
]

# Prohibit creation of duplicate IP addresses
# Default: False
ENFORCE_GLOBAL_UNIQUE = True

# Allow to retrieve all entries at once via API (using ?limit=0)
# Default: 1000
MAX_PAGE_SIZE = None
EOF

sed -e 's/User=netbox/User=nobody/' -e 's/Group=netbox/Group=nobody/' -i contrib/*.service

# RHEL brp-mangle-shebangs rejects ambiguous `python` (must be python2/python3).
# 4.7.4 manage.py is already python3; keep the rewrite so a later tarball cannot regress.
sed -i 's|^#!/usr/bin/env python$|#!/usr/bin/env python3|' %{name}/manage.py

%install
install -d %{buildroot}/opt
install -d %{buildroot}/etc
install -d %{buildroot}/etc/logrotate.d
install -d %{buildroot}/var
install -d %{buildroot}/var/log
install -d %{buildroot}/var/log/netbox
cd ..
cp -r %{name}-%{version} %{buildroot}/opt/%{name}
install -d %{buildroot}%{_unitdir}
cp %{name}-%{version}/contrib/*.service %{buildroot}%{_unitdir}
%{__install} -D -m 0644 %{SOURCE2} %{buildroot}/%{_sysconfdir}/logrotate.d/netbox
%{__install} -D -m 0640 %{SOURCE3} %{buildroot}/var/log/netbox/netbox.log

%files
%{_unitdir}
/opt/%{name}
%config(noreplace) /opt/%{name}/%{name}/%{name}/configuration.py
%config(noreplace) %{_sysconfdir}/logrotate.d/netbox
%config(noreplace) /var/log/netbox/netbox.log

%post
# NetBox 4.5+ refuses to save a new API token until a pepper exists.
# An existing pepper is kept; replacing it invalidates v2 tokens.
ensure_api_token_peppers() {
    cfg=/opt/netbox/netbox/netbox/configuration.py
    if grep -q '^API_TOKEN_PEPPERS' "$cfg" && ! grep -qx 'API_TOKEN_PEPPERS = {}' "$cfg"; then
        return
    fi

    pepper=$(pwgen 64 1)
    if grep -qx 'API_TOKEN_PEPPERS = {}' "$cfg"; then
        %{__python3_binary} - "$cfg" "$pepper" <<'PY'
import pathlib, sys
path, pepper = sys.argv[1], sys.argv[2]
file = pathlib.Path(path)
file.write_text(file.read_text().replace(
    "API_TOKEN_PEPPERS = {}",
    "API_TOKEN_PEPPERS = {\n    1: '" + pepper + "',\n}",
    1,
))
PY
        return
    fi

    cat >> "$cfg" <<EOF

# Required to create v2 API tokens (NetBox 4.5+). Keep this value.
API_TOKEN_PEPPERS = {
    1: '${pepper}',
}
EOF
}

if [ $1 -eq 1 ]; then
    systemctl enable --now redis
    chown -R nobody /opt/netbox/netbox/{media,reports,scripts}

    export pgsql_pw=$(pwgen 32 1)
    export secret=$(pwgen 64 1)

    sudo -Hiu postgres %{__psql_binary} -c 'CREATE DATABASE netbox;' -c "CREATE USER netbox WITH PASSWORD '$pgsql_pw'; ALTER DATABASE netbox OWNER TO netbox;"
    sudo -Hiu postgres %{__psql_binary} netbox -c "GRANT CREATE ON SCHEMA public TO netbox;"

    sed -e "s/'PASSWORD': '',           # PostgreSQL password/'PASSWORD': '$pgsql_pw',           # PostgreSQL password/" \
        -e "s/^SECRET_KEY = ''$/SECRET_KEY = '$secret'/" \
        -i /opt/netbox/netbox/netbox/configuration.py

    ensure_api_token_peppers

    PYTHON=%{__python3_binary} /opt/netbox/upgrade.sh

    chmod -R o-rwx /var/log/netbox
    chown -R nobody:nobody /var/log/netbox

    systemctl daemon-reload
    systemctl enable --now netbox netbox-rq
fi

if [ $1 -gt 1 ]; then
    systemctl disable --now netbox-housekeeping.timer >/dev/null 2>&1 || true
    systemctl stop netbox netbox-rq || true

    ensure_api_token_peppers

    PYTHON=%{__python3_binary} /opt/netbox/upgrade.sh

    chown -R nobody /opt/netbox/netbox/{media,reports,scripts}
    chmod -R o-rwx /var/log/netbox
    chown -R nobody:nobody /var/log/netbox

    systemctl daemon-reload
    systemctl enable --now netbox netbox-rq
fi

%changelog
* Wed Nov  4 2026 Patrick Reichel <patrick.reichel@nmsprime.com> - 4.7.4-1
- Update to 4.7.4
- PostgreSQL contrib (ltree); drop housekeeping units removed in 4.4
- Generate API_TOKEN_PEPPERS when missing; run upgrade.sh on package upgrade

* Thu Oct  8 2025 Ole Ernst <ole.ernst@nmsprime.com> - 4.1.11-3
- Rocky 9: python3.12, redis, PostgreSQL 16; brp shebang fix for manage.py

* Wed Mar 12 2025 Patrick Reichel <patrick.reichel@nmsprime.com> - 4.1.11-2
- Bugfix; allow autologin cookie in iframe again

* Wed Mar 12 2025 Patrick Reichel <patrick.reichel@nmsprime.com> - 4.1.11-1
- Switch to version 4.1.11

* Wed Oct 23 2024 Patrick Reichel <patrick.reichel@nmsprime.com> - 4.1.5-1
- Switch to version 4.1.5

* Wed Sep 20 2023 Ole Ernst <ole.ernst@nmsprime.com> - 3.5.4-1
- Initial RPM release
