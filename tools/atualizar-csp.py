#!/usr/bin/env python3
"""Recalcula o hash do script do app e atualiza a política de segurança (CSP) no index.html.
Rode depois de qualquer mudança no <script> do index.html:  python3 tools/atualizar-csp.py
Sem isso o navegador bloqueia o próprio app (o hash não bate)."""
import base64, hashlib, re, sys, pathlib

ARQ = pathlib.Path(__file__).resolve().parent.parent / 'index.html'
SUPA = 'https://qlksntoamjutmycrqidf.supabase.co'

html = ARQ.read_text(encoding='utf-8')
scripts = re.findall(r'<script>(.*?)</script>', html, re.S)
if len(scripts) != 1:
    sys.exit(f'Esperava 1 script embutido, achei {len(scripts)}. Atualize este arquivo.')
h = base64.b64encode(hashlib.sha256(scripts[0].encode('utf-8')).digest()).decode()

csp = '; '.join([
    "default-src 'self'",
    f"script-src 'self' 'sha256-{h}'",
    "style-src 'self' 'unsafe-inline'",
    f"img-src 'self' data: blob: {SUPA} https://i.ytimg.com",
    f"media-src 'self' blob: {SUPA}",
    "font-src 'self'",
    f"connect-src 'self' {SUPA} wss://qlksntoamjutmycrqidf.supabase.co https://ntfy.sh",
    "frame-src https://www.youtube-nocookie.com https://www.instagram.com",
    "worker-src 'self'",
    "manifest-src 'self'",
    "object-src 'none'",
    "base-uri 'none'",
    "form-action 'none'",
    "upgrade-insecure-requests",
])
tag = f'<meta http-equiv="Content-Security-Policy" content="{csp}">'
if '<meta http-equiv="Content-Security-Policy"' in html:
    html = re.sub(r'<meta http-equiv="Content-Security-Policy" content="[^"]*">', tag, html, count=1)
else:
    html = html.replace('<meta charset="utf-8">\n', '<meta charset="utf-8">\n' + tag + '\n', 1)
if '<meta name="referrer"' not in html:
    html = html.replace(tag + '\n', tag + '\n<meta name="referrer" content="strict-origin-when-cross-origin">\n', 1)
ARQ.write_text(html, encoding='utf-8')
print('CSP atualizada · sha256-' + h[:10] + '…')
