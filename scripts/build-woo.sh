#!/usr/bin/env bash
# Build the WooCommerce Marketplace package of the free Sieve.
#
# existing-checked: sieve-pro/scripts/build-woo.sh - it strips licence code a free
# plugin does not have and builds from source; this one starts from the package
# already published on WordPress.org (built assets, .distignore applied), so the
# Woo copy is byte for byte the reviewed wp.org code apart from the links below.
#
# Woo lists a freemium product as two submissions (free and paid). Links that sell
# outside the Marketplace go: the upgrade button points at the Sieve PRO listing on
# WooCommerce.com, Plugin URI at the free listing. The privacy notice link stays.
#
# Same script in every free plugin with a Woo listing; only the three lines below differ.
# Usage: scripts/build-woo.sh
#   WOO_PRODUCT_URL  Plugin URI. Default https://woocommerce.com/products/<slug>/
#   WOO_PRO_URL      upgrade button target. Default https://woocommerce.com/products/<pro slug>/
# Output: /tmp/woo/<slug>-<version>.zip
set -euo pipefail

SLUG=plogins-customs           # wp.org slug = zip and folder name
MAIN=customs.php
PRO_SLUG=plogins-customs-pro

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(sed -n 's/^ \* Version: *//p' "$ROOT/$MAIN" | tr -d '\r')"
export SLUG MAIN PRO_SLUG
export WOO_PRODUCT_URL="${WOO_PRODUCT_URL:-https://woocommerce.com/products/$SLUG/}"
export WOO_PRO_URL="${WOO_PRO_URL:-https://woocommerce.com/products/$PRO_SLUG/}"
OUT=/tmp/woo
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL -o "$WORK/wporg.zip" "https://downloads.wordpress.org/plugin/$SLUG.$VERSION.zip"
unzip -q "$WORK/wporg.zip" -d "$WORK"
STAGE="$WORK/$SLUG"
cp -R "$ROOT/woo/." "$STAGE/"

python3 - "$STAGE" "$VERSION" <<'PY'
import os, re, sys

stage, version = sys.argv[1], sys.argv[2]
url, pro = os.environ['WOO_PRODUCT_URL'], os.environ['WOO_PRO_URL']
slug, main, pro_slug = os.environ['SLUG'], os.environ['MAIN'], os.environ['PRO_SLUG']
SELLS = re.compile(r'freemius|plogins\.com(?!(/[a-z]{2})?/[a-z0-9-]+/(privacy|docs)\b)|wp ?desk|wpdesk', re.I)

def fail(msg):
    sys.exit('build-woo: ' + msg)

def edit(rel, fn, optional=False):
    p = os.path.join(stage, rel)
    if optional and not os.path.exists(p):
        return
    old = open(p, encoding='utf-8').read()
    new = fn(old)
    if new == old:
        fail('nothing changed in ' + rel)
    open(p, 'w', encoding='utf-8').write(new)

old_uri = re.search(r'^ \* Plugin URI:\s*(\S+)', open(os.path.join(stage, main)).read(), re.M).group(1)
edit(main, lambda t: re.sub(r'^( \* Plugin URI:\s*)\S+', lambda m: m.group(1) + url, t, count=1, flags=re.M))

# The Plugin URI string (and its translations) sits in the catalogues after the header.
import subprocess
uri_re = re.compile(r'https://plogins\.com/(?:[a-z]{2}/)?' + re.escape(slug) + r'/(?=")')
lang = os.path.join(stage, 'languages')
for name in os.listdir(lang) if os.path.isdir(lang) else []:
    p = os.path.join(lang, name)
    if name.endswith(('.po', '.pot')):
        t = open(p, encoding='utf-8').read()
        open(p, 'w', encoding='utf-8').write(uri_re.sub(url, t))
    elif name.endswith('.mo'):
        t = subprocess.run(['msgunfmt', p], capture_output=True, text=True, check=True).stdout
        if uri_re.search(t):
            subprocess.run(['msgfmt', '-o', p, '-'], input=uri_re.sub(url, t), text=True, check=True)

def upsell(t):
    t = re.sub(r"'https://plogins\.com/[a-z0-9-]+/pricing/'", repr(pro), t)
    t = re.sub(r"'campaign'\s*=>\s*'[^']*'", "'campaign'   => ''", t)
    t = re.sub(r"'locales'\s*=>\s*\[[^\]]*\]", "'locales'    => []", t)
    return re.sub(r'generated from the plogins\.com registry', 'generated from the plugin registry', t)
edit('config/pro-upsell.php', upsell, optional=True)

# Locale rewrite and campaign tags are off (empty lists above); only the literals remain.
edit('src/Admin/ProUpsell.php', lambda t: re.sub(r'https://plogins\.com/[a-z0-9-]+/pricing/', pro, t)
     .replace("'#^https://plogins\\.com/#', 'https://plogins.com/'", "'#^https://woocommerce\\.com/#', 'https://woocommerce.com/'")
     .replace('when plogins.com publishes one', 'when the store publishes one')
     .replace('generated from the\n * plogins.com registry', 'generated from the\n * plugin registry'), optional=True)

# Code comments that name the licence SDK of the other builds are not sales copy; reword them.
for root, _, files in os.walk(stage):
    for f in files:
        if f.endswith('.php'):
            p = os.path.join(root, f)
            lines = open(p, encoding='utf-8').read().split('\n')
            new = [re.sub(r'freemius-init\.php', 'licence init file', re.sub(r'Freemius', 'licence SDK', l)) if re.match(r'\s*(\*|//|#)', l) else l for l in lines]
            if new != lines:
                open(p, 'w', encoding='utf-8').write('\n'.join(new))

path = os.path.join(stage, 'readme.txt')
readme = open(path, encoding='utf-8').read().split('== Changelog ==')[0].rstrip() + '\n'
kept = []
for line in readme.split('\n'):
    if re.search(r'github\.com/\S+/(issues|discussions)', line):
        continue
    if not SELLS.search(line):
        kept.append(line)
    elif not re.match(r'\s*(\*|\d+\.|=)', line):
        kept.append(' '.join(s for s in re.split(r'(?<=[.!?])\s+', line) if not SELLS.search(s)))
readme = re.sub(r'\n{3,}', '\n\n', '\n'.join(kept))
if not re.search(rf'^Stable tag:\s*{re.escape(version)}\s*$', readme, re.M):
    fail('readme.txt Stable tag differs from Version ' + version)
open(path, 'w', encoding='utf-8').write(readme)

top = re.search(r'^\d{4}-\d{2}-\d{2} - version (\S+)', open(os.path.join(stage, 'changelog.txt')).read(), re.M)
if not top or top.group(1) != version:
    fail('woo/changelog.txt top entry must be version ' + version)
PY

if leak="$(python3 - "$STAGE" <<'LEAK'
import os, re, sys
pat = re.compile(r'freemius|plogins\.com(?!(/[a-z]{2})?/[a-z0-9-]+/(privacy|docs)\b)|wp ?desk|wpdesk', re.I)
for root, _, files in os.walk(sys.argv[1]):
    for f in files:
        p = os.path.join(root, f)
        if pat.search(open(p, encoding='utf-8', errors='ignore').read()):
            print(p)
LEAK
)" && [ -n "$leak" ]; then
    echo "build-woo: still sells outside Woo:" >&2
    echo "$leak" >&2
    exit 1
fi

mkdir -p "$OUT"
ZIP="$OUT/$SLUG-$VERSION.zip"
rm -f "$ZIP"
(cd "$WORK" && zip -qr "$ZIP" "$SLUG")
echo "Built $ZIP"
