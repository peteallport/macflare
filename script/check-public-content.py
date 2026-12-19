#!/usr/bin/env python3
"""Validate indexed content without printing private matches or editing the index.

Created by Peter C. Allport
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def git(*args):
    return subprocess.check_output(['git', *args])


def project_issue(data):
    # Xcode's JSON may include trailing commas. Never alter commas inside strings
    # or let a duplicate key hide a previous value from the privacy check.
    def unique(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError('duplicate key')
        return result

    try:
        source = data.decode('utf-8')
        source = re.sub(r'("(?:[^"\\]|\\.)*")|,(?=\s*[\]}])', r'\1', source)
        project = json.loads(source, object_pairs_hook=unique)
    except (ValueError, RecursionError):
        return 'invalid project JSON'
    if not isinstance(project, dict) or not isinstance(project.get('targets'), list) or not project['targets']:
        return 'missing project targets'

    signing = {'DEVELOPMENT_TEAM', 'CODE_SIGN_IDENTITY', 'PROVISIONING_PROFILE', 'PROVISIONING_PROFILE_SPECIFIER'}
    public = {'com.example.macflare', 'com.example.macflareTests', 'com.example.macflareUITests'}
    owners = {}
    for index, item in enumerate([project, *project['targets']]):
        if not isinstance(item, dict) or not isinstance(item.get('build-settings', {}), dict):
            return 'invalid build settings'
        settings = item.get('build-settings', {})
        if index and 'PRODUCT_BUNDLE_IDENTIFIER' not in settings:
            return 'each target must define a public bundle identifier inline'
        for key, value in settings.items():
            name = key.partition('[')[0].strip()
            if name.upper() in {'CLOUDFLARE_CLIENT_ID', 'CLOUDFLARE_OAUTH_CLIENT_ID', 'MACFLARE_REGISTRATION_HOST'} and value:
                return 'private registration setting'
            if name in signing and value != '':
                return 'nonempty ' + name
            if name == 'PRODUCT_BUNDLE_IDENTIFIER':
                if not isinstance(value, str) or value not in public:
                    return 'non-public bundle identifier'
                if index and owners.setdefault(value, index) != index:
                    return 'project shares a bundle identifier across targets'
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--history', action='store_true')
    parser.add_argument('--revision', action='append', help='Commit or tag whose full ancestry is checked; defaults to HEAD')
    parser.add_argument('--all-history', action='store_true', help='Audit every local ref, including retired branches')
    args = parser.parse_args()
    history = args.history or args.all_history
    revisions = []
    if history and not args.all_history:
        for revision in args.revision or ['HEAD']:
            revisions.append(git('rev-parse', '--verify', '--end-of-options', revision + '^{commit}').decode().strip())
    history_args = ['--all'] if args.all_history else revisions
    if not shutil.which('gitleaks'):
        sys.exit('Commit blocked: required tool gitleaks is unavailable.')
    findings = []
    # Deliberately no general email/name detector: public attribution is intended.
    rules = {
        'local-home-path': re.compile(rb'/(?:Users|home)/[A-Za-z0-9_.-]+/'),
        'private-account-id': re.compile(rb'(?i)(?:account[_-]?id|zone[_-]?id)[\s"\x27:=]+[a-f0-9]{32}\b'),
        'oauth-client-id': re.compile(
            rb'(?i)client[_-]?id(?:\[[^\r\n\]]+\])*'
            rb'(?:["\x27]?\s*[:=]\s*["\x27]?|</key>\s*<string>)'
            rb'[a-z0-9_-]{32}(?![a-z0-9_-])'
        ),
        'private-key': re.compile(rb'-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----'),
    }
    entries = []
    project = b'macflare.xcodeproj/project.xcproj'
    has_project = False
    for entry in git('ls-files', '--stage', '-z').split(b'\0'):
        if not entry:
            continue
        meta, raw_path = entry.split(b'\t', 1)
        mode, oid, stage = meta.split()
        if raw_path == project and mode in (b'100644', b'100755'):
            has_project = True
        if raw_path.lower() == b'macflare.xcodeproj/project.pbxproj':
            findings.append((os.fsdecode(raw_path), 'unexpected legacy project'))
        if stage != b'0':
            findings.append((os.fsdecode(raw_path), 'unresolved-index'))
        elif mode != b'160000':
            entries.append((raw_path, oid))
    if not has_project:
        findings.append((os.fsdecode(project), 'project missing or not a regular file'))
    # Enforce the current storage layout on the full index and each pushed tip.
    # Older versions used a shared service. Continue scanning all history for secrets.
    snapshots = set(entries)
    if history:
        # A file deleted or renamed later is still public in earlier commits.
        for commit in git('rev-list', *history_args).splitlines():
            for entry in git('ls-tree', '-rz', '--full-tree', commit.decode()).split(b'\0'):
                if not entry:
                    continue
                meta, raw_path = entry.split(b'\t', 1)
                _, kind, oid = meta.split()
                if kind == b'blob':
                    entries.append((raw_path, oid))
                    if commit.decode() in revisions:
                        snapshots.add((raw_path, oid))
    for raw_path, oid in sorted(set(entries)):
        name = os.fsdecode(raw_path)
        path = Path(name)
        lower = name.lower()
        if (path.suffix.lower() in {'.p12', '.pfx', '.mobileprovision', '.provisionprofile', '.key',
                                    '.p8', '.cer', '.cert', '.crt', '.pem', '.keychain-db'}
                or path.name.lower() in {'oauth.local.json', 'identities.local.json', 'signing.xcconfig',
                                         'localkeychain.entitlements', 'localsigning.xcconfig'}
                or path.name.lower().startswith('authkey_')
                or lower.endswith('.local.xcconfig')
                or path.name.lower() in {'.env', 'development.xcconfig', 'buildserver.json', 'id_rsa', 'id_ed25519'}
                or (path.name.startswith('.env.') and path.name not in {'.env.example', '.env.template'})
                or re.search(r'(^|/)(?:private|captures|account-exports|\.swapify)/', lower)):
            findings.append((name, 'private-file'))
        data = git('cat-file', 'blob', oid.decode())
        if lower.endswith('.xcproj'):
            issue = project_issue(data)
            if issue:
                findings.append((name, issue))
        if lower.endswith('.xcconfig') and re.search(
                rb'(?im)^[ \t]*(?:PRODUCT_BUNDLE_IDENTIFIER|DEVELOPMENT_TEAM(?![ \t]*=[ \t]*YOUR_TEAM_ID_HERE[ \t]*$)|'
                rb'PROVISIONING_PROFILE(?:_SPECIFIER)?|'
                rb'CODE_SIGN_IDENTITY|(?:\w+_)?KEYCHAIN_(?:SERVICE|ACCESS_GROUP))(?:\[[^\r\n\]]+\])*'
                rb'[ \t]*=[ \t]*["\x27]?[a-z0-9]', data):
            findings.append((name, 'private-build-identity'))
        if lower.endswith(('.entitlements', '.plist')) and re.search(
                rb'<key>\s*(?:keychain-access-groups|(?:com\.apple\.)?application-identifier)\s*</key>', data):
            findings.append((name, 'private-keychain-entitlement'))
        if lower.endswith(('.entitlements', '.plist')) and re.search(
                rb'<key>\s*com\.apple\.developer\.ubiquity-kvstore-identifier\s*</key>\s*'
                rb'<string>(?!\$\(TeamIdentifierPrefix\)\$\(PRODUCT_BUNDLE_IDENTIFIER\)</string>)', data):
            findings.append((name, 'private-icloud-identity'))
        if lower.startswith(('macflare/', 'packages/macflarekit/sources/')) and lower.endswith('.swift') and (raw_path, oid) in snapshots:
            if re.search(rb'(?i)(?:\b(?:keychain)?service\s*(?::\s*String\s*)?[=:]|'
                         rb'kSecAttr(?:Service|AccessGroup)(?:\s+as\s+String)?\s*\]?\s*[=:])\s*"[^"\\]', data):
                findings.append((name, 'literal-keychain-identity'))
        for rule, pattern in rules.items():
            if pattern.search(data):
                findings.append((name, rule))
    # Ignore project/env allowlists: secrets may not exempt themselves with comments.
    with tempfile.TemporaryDirectory(prefix='macflare-public-') as directory:
        config = Path(directory) / 'rules.toml'
        config.write_text('[extend]\nuseDefault = true\n')
        report = Path(directory) / 'report.json'
        command = ['gitleaks', 'git', '--no-banner', '--redact=100',
                   '--ignore-gitleaks-allow', '--gitleaks-ignore-path', os.devnull,
                   '--config', str(config), '--report-format=json', '--report-path', str(report)]
        scans = [['--staged']]
        if history:
            scans.append(['--log-opts=--full-history --diff-merges=first-parent ' + ' '.join(history_args)])
        for scope in scans:
            report.unlink(missing_ok=True)
            result = subprocess.run(command + scope, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if result.returncode not in (0, 1) or not report.exists():
                sys.exit('Public-content check failed: Gitleaks could not complete; no scanner output published.')
            detected = json.loads(report.read_text())
            for finding in detected:
                findings.append((finding['File'], finding['RuleID']))
            if result.returncode and not detected:
                sys.exit('Public-content check failed: Gitleaks did not complete successfully.')
    for name, rule in sorted(set(findings)):
        # JSON escapes newlines/control characters in filenames. Never print matches.
        print(f'Public-content check blocked: {json.dumps(name)} ({rule})')
    if findings:
        return 1
    print('Public-content checks passed (credentials and private operational patterns).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
