#!/usr/bin/env python3
"""
pfSense Configuration Backup & Redaction Tool
Downloads the config.xml backup from a pfSense firewall via its webConfigurator
(diag_backup.php) with CSRF handling, and optionally produces a redacted XML copy
with sensitive data (passwords, keys, certificates, tokens, community strings,
and optionally public IPs/MACs) scrubbed for safe auditing or sharing.
"""

import argparse
import copy
import getpass
import http.cookiejar
import ipaddress
import logging
import os
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from argparse import RawTextHelpFormatter

__scriptName__ = os.path.basename(sys.argv[0])
__version__ = '2026.12.25.1'
__updated__ = '25 December 2026'

progname = __scriptName__.split(".")[0]

log = logging.getLogger(__scriptName__)

DEFAULT_RAW_FILENAME = "pfsense_config.xml"
DEFAULT_REDACTED_FILENAME = "pfsense_config_redacted.xml"

# Tag name substrings indicating sensitive credentials/keys/tokens
SENSITIVE_TAG_PATTERNS = re.compile(
    r'(password|passwd|bcrypt-hash|md5-hash|nt-hash|presharedkey|ipsecpsk|psk|'
    r'secret|token|apikey|api_key|access_key|secret_access_key|private|prv|'
    r'accountkey|bindpw|rocommunity|rwcommunity|community|passphrase|'
    r'authorizedkeys|tlspskvalue|userkey|maxmind_key|dns_cf_token|dns_cfcf_account_id|'
    r'auth_user|auth_pass|eap_password|radiussecret|shared_key|tls_key|wireguard_key|'
    r'jwt|credential|ha_certificates|ssloffloadcert)',
    re.IGNORECASE,
)

# Certificate/key payload tags (exact tag names)
CERT_AND_KEY_TAGS = {
    'crt',
    'prv',
    'tls',
    'key',
    'ca',
    'csr',
    'caref_key',
    'cert_key',
    'privatekey',
    'publickey',
    'authorizedkeys',
    'bcrypt-hash',
    'md5-hash',
    'nt-hash',
    'sha512-hash',
    'password',
    'ipsecpsk',
    'pre-shared-key',
    'presharedkey',
    'secret',
    'passphrase',
    'rocommunity',
    'rwcommunity',
    'bindpw',
    'accountkey',
    'tlspskvalue',
    'dns_cf_token',
    'dns_cf_key',
    'maxmind_key',
    'influx_token',
    'userkey',
    'access_key',
    'secret_access_key',
}

# Tags holding DNS upstream/forwarding addresses
DNS_IP_TAGS = {'dnsserver', 'pfbextdns'}
DNS_IP_TAG_RE = re.compile(r'^dns_server\d+$', re.IGNORECASE)

# Patterns matching PEM blocks, URLs with embedded credentials, or webhooks
PEM_BLOCK_RE = re.compile(
    r'-----BEGIN [A-Z0-9 ]+-----.*?-----END [A-Z0-9 ]+-----',
    re.DOTALL,
)
URL_CRED_RE = re.compile(r'([a-zA-Z][a-zA-Z0-9+.-]*://)([^/\s:@]+):([^/\s@]+)@')
WEBHOOK_URL_RE = re.compile(
    r'https?://(?:hooks\.slack\.com|discord(?:app)?\.com/api/webhooks|'
    r'api\.telegram\.org/bot|outlook\.office\.com/webhook)[^\s<"]*',
    re.IGNORECASE,
)
IPV4_RE = re.compile(r'\b(?:\d{1,3}\.){3}\d{1,3}\b')
MAC_RE = re.compile(r'\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b')
EMAIL_RE = re.compile(r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b')
CSRF_RE = re.compile(r'name=[\'"]__csrf_magic[\'"]\s+value=[\'"]([^\'"]+)[\'"]')


def setup_logging(loglevel_str="INFO"):
    """Sets up the script logger and applies the requested logging level."""
    loglevel = getattr(logging, loglevel_str.upper(), logging.INFO)
    log.setLevel(loglevel)

    if not log.handlers:
        handler = logging.StreamHandler()
        formatter = logging.Formatter('%(levelname)s: %(message)s')
        handler.setFormatter(formatter)
        log.addHandler(handler)
    else:
        log.handlers[0].setLevel(loglevel)


def resolve_credential(cli_value, env_names):
    """Resolves a credential from CLI arg, then ordered environment variables."""
    if cli_value:
        return cli_value
    for env_name in env_names:
        val = os.environ.get(env_name)
        if val:
            log.debug('Using value from environment variable %s.', env_name)
            return val
    return None


def resolve_output_path(explicit_path, default_filename, output_dir=None):
    """Resolves an output file path using output_dir when explicit_path is omitted."""
    if explicit_path:
        if output_dir and os.path.dirname(explicit_path) == "":
            return os.path.join(output_dir, explicit_path)
        return explicit_path
    if output_dir:
        return os.path.join(output_dir, default_filename)
    return default_filename


def prompt_if_missing(value, prompt_text, secret=False):
    """Returns value if provided, otherwise prompts interactively."""
    if value:
        return value
    try:
        entered = getpass.getpass(prompt_text) if secret else input(prompt_text)
        return entered.strip()
    except (KeyboardInterrupt, EOFError):
        print("\nAborted.")
        sys.exit(1)


def extract_csrf_token(html_text):
    """Extracts the pfSense __csrf_magic token from an HTML form response."""
    match = CSRF_RE.search(html_text)
    if match:
        return match.group(1)
    # Alternate attribute order fallback
    alt_match = re.search(r'value=[\'"]([^\'"]+)[\'"]\s+name=[\'"]__csrf_magic[\'"]', html_text)
    return alt_match.group(1) if alt_match else None


def build_opener(verify_ssl=True):
    """Builds a urllib opener with cookie jar and SSL context."""
    cookie_jar = http.cookiejar.CookieJar()
    cookie_handler = urllib.request.HTTPCookieProcessor(cookie_jar)

    ctx = ssl.create_default_context()
    if not verify_ssl:
        log.warning("SSL certificate verification is disabled (--insecure).")
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE

    https_handler = urllib.request.HTTPSHandler(context=ctx)
    return urllib.request.build_opener(cookie_handler, https_handler)


def download_pfsense_config(host, username, password, verify_ssl=True, include_rrd=False, timeout=30):
    """Authenticates to pfSense webConfigurator and downloads config.xml via diag_backup.php."""
    base_url = host.rstrip('/')
    # noinspection HttpUrlsUsage
    if not base_url.startswith(('http://', 'https://')):
        base_url = f"https://{base_url}"

    backup_url = f"{base_url}/diag_backup.php"
    opener = build_opener(verify_ssl=verify_ssl)

    # 1. GET diag_backup.php to obtain session cookie & initial CSRF token
    log.info('Connecting to pfSense backup endpoint: %s', backup_url)
    req = urllib.request.Request(backup_url, headers={'User-Agent': f'{__scriptName__}/{__version__}'})
    with opener.open(req, timeout=timeout) as resp:
        login_html = resp.read().decode('utf-8', errors='replace')

    csrf_token = extract_csrf_token(login_html)
    if not csrf_token:
        raise RuntimeError("Could not extract __csrf_magic token from pfSense login page.")
    log.debug("Obtained initial CSRF token.")

    # 2. POST login credentials
    login_data = urllib.parse.urlencode(
        {
            '__csrf_magic': csrf_token,
            'usernamefld': username,
            'passwordfld': password,
            'login': 'Login',
        }
    ).encode('utf-8')

    log.info("Authenticating as user '%s'...", username)
    req_login = urllib.request.Request(
        backup_url,
        data=login_data,
        headers={
            'User-Agent': f'{__scriptName__}/{__version__}',
            'Content-Type': 'application/x-www-form-urlencoded',
        },
    )
    with opener.open(req_login, timeout=timeout) as resp:
        post_login_html = resp.read().decode('utf-8', errors='replace')

    if 'usernamefld' in post_login_html and 'passwordfld' in post_login_html:
        raise RuntimeError("Authentication failed (login form returned). Check username/password.")

    csrf_token_2 = extract_csrf_token(post_login_html)
    if not csrf_token_2:
        raise RuntimeError("Authenticated, but could not extract __csrf_magic token from diag_backup.php.")
    log.debug("Obtained post-login CSRF token for backup download.")

    # 3. POST backup download request
    payload = {
        '__csrf_magic': csrf_token_2,
        'download': 'download',
    }
    if not include_rrd:
        payload['donotbackuprrd'] = 'yes'

    download_data = urllib.parse.urlencode(payload).encode('utf-8')
    log.info("Downloading config.xml backup...")
    req_download = urllib.request.Request(
        backup_url,
        data=download_data,
        headers={
            'User-Agent': f'{__scriptName__}/{__version__}',
            'Content-Type': 'application/x-www-form-urlencoded',
        },
    )
    with opener.open(req_download, timeout=timeout) as resp:
        xml_bytes = resp.read()

    # Quick sanity check that response is pfSense XML
    if b'<pfsense>' not in xml_bytes[:2000]:
        raise RuntimeError("Downloaded payload does not look like a pfSense config.xml (<pfsense> tag missing).")

    log.info('Successfully downloaded config.xml (%s bytes).', len(xml_bytes))
    return xml_bytes


def is_public_ip(ip_str):
    """Returns True if ip_str is a valid non-private/global IPv4 address."""
    try:
        ip_obj = ipaddress.ip_address(ip_str)
        return not (
            ip_obj.is_private or ip_obj.is_loopback or ip_obj.is_link_local or ip_obj.is_reserved or ip_obj.is_multicast
        )
    except ValueError:
        return False


def is_dns_ip_tag(tag_lower):
    """Returns True if tag_lower holds DNS upstream/forwarding server addresses."""
    return tag_lower in DNS_IP_TAGS or bool(DNS_IP_TAG_RE.match(tag_lower))


def scrub_text_value(text, redact_public_ips=True, redact_macs=True, redact_emails=True):
    """Scrubs inline secrets (PEM blocks, URL creds, webhooks, public IPs, MACs, emails)."""
    if not text:
        return text, 0
    count = 0

    new_text, n = PEM_BLOCK_RE.subn('[REDACTED_PEM_BLOCK]', text)
    count += n
    text = new_text

    new_text, n = URL_CRED_RE.subn(r'\1[REDACTED_USER]:[REDACTED_PASS]@', text)
    count += n
    text = new_text

    new_text, n = WEBHOOK_URL_RE.subn('[REDACTED_WEBHOOK_URL]', text)
    count += n
    text = new_text

    if redact_emails:
        new_text, n = EMAIL_RE.subn('[REDACTED_EMAIL]', text)
        count += n
        text = new_text

    if redact_macs:
        new_text, n = MAC_RE.subn('XX:XX:XX:XX:XX:XX', text)
        count += n
        text = new_text

    if redact_public_ips:

        def _ip_repl(m):
            nonlocal count
            val = m.group(0)
            if is_public_ip(val):
                count += 1
                return 'XXX.XXX.XXX.XXX'
            return val

        text = IPV4_RE.sub(_ip_repl, text)

    return text, count


def redact_pfsense_xml(
    root,
    redact_public_ips=True,
    redact_macs=True,
    redact_emails=True,
    keep_dns_ips=False,
):
    """Returns a deep-copied, redacted XML root element and redaction stats."""
    redacted_root = copy.deepcopy(root)
    stats = {
        'tag_redactions': 0,
        'inline_redactions': 0,
    }

    for elem in redacted_root.iter():
        tag_lower = elem.tag.lower()
        elem_redact_public_ips = redact_public_ips and not (keep_dns_ips and is_dns_ip_tag(tag_lower))

        # Scrub exact sensitive/cert/key tags or tags matching sensitive patterns
        if elem.text and elem.text.strip():
            if tag_lower in CERT_AND_KEY_TAGS or SENSITIVE_TAG_PATTERNS.search(tag_lower):
                elem.text = '[REDACTED]'
                stats['tag_redactions'] += 1
            else:
                new_text, n = scrub_text_value(
                    elem.text,
                    redact_public_ips=elem_redact_public_ips,
                    redact_macs=redact_macs,
                    redact_emails=redact_emails,
                )
                if n > 0:
                    elem.text = new_text
                    stats['inline_redactions'] += n

        # Scrub attributes if any contain inline credentials or public IPs
        for attr_key, attr_val in list(elem.attrib.items()):
            if SENSITIVE_TAG_PATTERNS.search(attr_key.lower()):
                elem.attrib[attr_key] = '[REDACTED]'
                stats['tag_redactions'] += 1
            else:
                new_val, n = scrub_text_value(
                    attr_val,
                    redact_public_ips=redact_public_ips,
                    redact_macs=redact_macs,
                    redact_emails=redact_emails,
                )
                if n > 0:
                    elem.attrib[attr_key] = new_val
                    stats['inline_redactions'] += n

    return redacted_root, stats


def write_xml(root, output_path):
    """Formats and writes an XML element tree to disk."""
    parent_dir = os.path.dirname(output_path)
    if parent_dir:
        os.makedirs(parent_dir, exist_ok=True)
    tree = ET.ElementTree(root)
    ET.indent(tree, space="\t", level=0)
    tree.write(output_path, encoding='utf-8', xml_declaration=True)
    log.info('Wrote XML file: %s', output_path)


def verify_step(output_path, label="Output", stats=None):
    """Verify generated XML structural integrity and output summary."""
    try:
        tree = ET.parse(output_path)
        root = tree.getroot()
        version_node = root.find('version')
        hostname_node = root.find('system/hostname')
        version_val = version_node.text if version_node is not None else "Not set"
        hostname_val = hostname_node.text if hostname_node is not None else "Not set"

        print(f"\n[Verification Summary - {label}]")
        print(f"  File:             {output_path}")
        print(f"  Status:           Valid XML (root: <{root.tag}>)")
        print(f"  pfSense version:  {version_val}")
        print(f"  hostname:         {hostname_val}")
        if stats is not None:
            print(f"  Tags redacted:    {stats['tag_redactions']}")
            print(f"  Inline scrubbed:  {stats['inline_redactions']}")
        print()
    except (ET.ParseError, OSError) as e:
        log.error('Verification Failed for %s: %s', output_path, e)


def main():
    prog_usage = f"""
Examples of use:
  {__scriptName__} -H pfsense.johnson.int -u admin --redact
  {__scriptName__} -H pfsense.johnson.int -u admin -d ./backups --redact --keep-dns-ips
  {__scriptName__} -H https://pfsense.johnson.int -k -o config.xml --redact -r config_redacted.xml
  PFSENSE_HOST=pfsense.johnson.int PFSENSE_USER=admin PFSENSE_PASS=... {__scriptName__} --redact
  {__scriptName__} --input-file existing_config.xml -d ./out --redact
  {__scriptName__} -L DEBUG --version
"""

    parser = argparse.ArgumentParser(
        formatter_class=RawTextHelpFormatter,
        description="pfSense Configuration Backup & Redaction Tool\nDownloads config.xml via diag_backup.php and optionally writes a redacted copy.",
        epilog=prog_usage,
    )

    parser.add_argument("-v", "--version", action="version", version=f"%(prog)s {__version__} ({__updated__})")
    parser.add_argument(
        "-L",
        "--loglevel",
        choices=['DEBUG', 'INFO', 'WARN', 'ERROR'],
        default='INFO',
        help="Set log level (default: INFO)",
    )

    # Source options: either download from pfSense or read an existing local XML
    parser.add_argument("-H", "--host", default=None, help="pfSense hostname or URL (falls back to PFSENSE_HOST)")
    parser.add_argument(
        "-u", "--username", default=None, help="pfSense webConfigurator username (falls back to PFSENSE_USER)"
    )
    parser.add_argument(
        "-p",
        "--password",
        default=None,
        help="pfSense webConfigurator password (falls back to PFSENSE_PASS or interactive prompt)",
    )
    parser.add_argument(
        "-k", "--insecure", action="store_true", help="Disable SSL certificate verification when connecting to pfSense"
    )
    parser.add_argument(
        "--include-rrd", action="store_true", help="Include RRD data in downloaded backup (excluded by default)"
    )
    parser.add_argument(
        "-i", "--input-file", default=None, help="Skip download and read an existing local config.xml file instead"
    )

    # Output & redaction options
    parser.add_argument(
        "-d",
        "--output-dir",
        default=None,
        help="Directory for raw and redacted XML outputs when -o/-r are not explicitly set",
    )
    parser.add_argument(
        "-o",
        "--output",
        default=None,
        help=f"Output path for downloaded raw config XML (default: {DEFAULT_RAW_FILENAME})",
    )
    parser.add_argument(
        "--redact", action="store_true", help="Generate a redacted XML file with sensitive fields scrubbed"
    )
    parser.add_argument(
        "-r",
        "--redacted-output",
        default=None,
        help=f"Output path for redacted XML (default: {DEFAULT_REDACTED_FILENAME})",
    )
    parser.add_argument(
        "--keep-public-ips", action="store_true", help="Do not redact public IPv4 addresses during redaction"
    )
    parser.add_argument(
        "--keep-dns-ips",
        action="store_true",
        help="Do not redact public IPv4 addresses in DNS server tags (<dnsserver>, pfbextdns)",
    )
    parser.add_argument("--keep-macs", action="store_true", help="Do not redact MAC addresses during redaction")
    parser.add_argument("--keep-emails", action="store_true", help="Do not redact email addresses during redaction")
    parser.add_argument(
        "--redact-only",
        action="store_true",
        help="When downloading with --redact, do not save the unredacted raw XML to disk",
    )

    args = parser.parse_args()
    setup_logging(args.loglevel)

    raw_output_path = resolve_output_path(args.output, DEFAULT_RAW_FILENAME, args.output_dir)
    redacted_output_path = resolve_output_path(args.redacted_output, DEFAULT_REDACTED_FILENAME, args.output_dir)

    log.debug("Started pfSense backup/redaction run")

    try:
        if args.input_file:
            if not os.path.exists(args.input_file):
                log.error('Input file not found: %s', args.input_file)
                sys.exit(1)
            log.info('Loading existing config from file: %s', args.input_file)
            tree = ET.parse(args.input_file)
            raw_root = tree.getroot()
        else:
            host = resolve_credential(args.host, ("PFSENSE_HOST",))
            host = prompt_if_missing(host, "Enter pfSense host (e.g. pfsense.johnson.int): ", secret=False)
            if not host:
                log.error("pfSense host cannot be empty.")
                sys.exit(1)

            username = resolve_credential(args.username, ("PFSENSE_USER", "PFSENSE_USERNAME"))
            username = prompt_if_missing(username, "Enter pfSense username: ", secret=False)
            if not username:
                log.error("Username cannot be empty.")
                sys.exit(1)

            password = resolve_credential(args.password, ("PFSENSE_PASS", "PFSENSE_PASSWORD"))
            password = prompt_if_missing(password, f"Enter password for '{username}': ", secret=True)

            xml_bytes = download_pfsense_config(
                host=host,
                username=username,
                password=password,
                verify_ssl=not args.insecure,
                include_rrd=args.include_rrd,
            )
            raw_root = ET.fromstring(xml_bytes)

            if not (args.redact and args.redact_only):
                write_xml(raw_root, raw_output_path)
                verify_step(raw_output_path, label="Raw Backup")

        if args.redact:
            log.info("Redacting sensitive data from configuration XML...")
            redacted_root, stats = redact_pfsense_xml(
                raw_root,
                redact_public_ips=not args.keep_public_ips,
                redact_macs=not args.keep_macs,
                redact_emails=not args.keep_emails,
                keep_dns_ips=args.keep_dns_ips,
            )
            write_xml(redacted_root, redacted_output_path)
            verify_step(redacted_output_path, label="Redacted Config", stats=stats)

    except Exception as e:
        log.error('Operation failed: %s', e)
        log.debug("Exception details:", exc_info=True)
        sys.exit(1)

    log.debug("Finished pfSense backup/redaction run successfully")


if __name__ == '__main__':
    main()
