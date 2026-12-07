/* ÁXIS: funciona sem internet depois da primeira abertura */
const VERSION = 'axis-v17';
const MIDIA = 'axis-midia'; // fotos dos exercícios: sobrevivem às trocas de versão
// Endereço da função de avisos (para o celular confirmar que recebeu a notificação)
try { importScripts('./config.js'); } catch (e) { /* sem nuvem */ }
const CFG = self.AXIS_CONFIG || {};
const FN = CFG.supabaseUrl ? CFG.supabaseUrl + '/functions/v1/descanso' : '';
const ASSETS = [
  './',
  './index.html',
  './manifest.webmanifest',
  './vendor/jspdf.umd.min.js',
  './vendor/supabase-2.118.0.js',
  './config.js',
  './icons/icon-192.png',
  './icons/icon-512.png',
  './icons/icon-maskable-512.png',
  './icons/apple-touch-icon.png',
  './icons/favicon-32.png',
  './fonts/cormorant-garamond-latin-500-normal.woff2',
  './fonts/cormorant-garamond-latin-600-normal.woff2',
  './fonts/jost-latin-400-normal.woff2',
  './fonts/jost-latin-500-normal.woff2',
  './fonts/jost-latin-600-normal.woff2'
];

self.addEventListener('install', event => {
  event.waitUntil(caches.open(VERSION).then(cache => cache.addAll(ASSETS)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== VERSION && k !== MIDIA).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

async function aparar(c) { const ks = await c.keys(); for (let i = 0; i < ks.length - 300; i++) await c.delete(ks[i]); }
const timeout = ms => new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), ms));

self.addEventListener('fetch', event => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // Fotos dos exercícios (Storage do Supabase): guardadas pelo caminho, sem o token, para abrir sem internet na academia.
  // Vídeos não entram aqui (o navegador pede em pedaços); só as imagens.
  if (req.destination === 'image' && /\/storage\/v1\/object\/sign\/exercicios\//.test(url.pathname)) {
    const chave = url.origin + url.pathname;
    event.respondWith(caches.open(MIDIA).then(c => c.match(chave).then(hit => hit || fetch(req.url, { mode: 'cors', credentials: 'omit' }).then(res => {
      if (res && res.ok) { c.put(chave, res.clone()); aparar(c); }
      return res;
    }).catch(() => fetch(req)))));
    return;
  }
  if (url.origin !== self.location.origin) return;

  // Página: tenta a versão nova (até 3 s, sinal fraco na academia) e cai para a guardada.
  if (req.mode === 'navigate') {
    event.respondWith(
      Promise.race([fetch(req), timeout(3000)])
        .then(res => {
          if (res && res.ok) { const copy = res.clone(); caches.open(VERSION).then(c => c.put('./index.html', copy)); }
          return res;
        })
        .catch(() => caches.match('./index.html').then(hit => hit || fetch(req)))
    );
    return;
  }

  // Arquivos fixos: do cache primeiro.
  event.respondWith(
    caches.match(req).then(hit => hit || fetch(req).then(res => {
      if (res && res.ok) { const copy = res.clone(); caches.open(VERSION).then(c => c.put(req, copy)); }
      return res;
    }))
  );
});

/* Aviso do descanso com o app em segundo plano */
let restGen = 0;
const ICON = './icons/icon-192.png';
async function closeTag(tag) {
  try {
    const list = await self.registration.getNotifications({ tag });
    list.forEach(n => n.close());
  } catch (e) { /* sem suporte: segue */ }
}
async function appVisible() {
  const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  return wins.some(w => w.visibilityState === 'visible');
}
self.addEventListener('message', event => {
  const d = event.data || {};
  if (d.type === 'rest-start') {
    const gen = ++restGen;
    const wait = Math.max(0, Math.min((d.end || 0) - Date.now(), 270000));
    event.waitUntil(new Promise(r => setTimeout(r, wait)).then(async () => {
      if (gen !== restGen || await appVisible()) return;
      await closeTag('rest-live');
      await self.registration.showNotification('Descanso acabou', {
        body: 'Hora da próxima série.', tag: 'rest-end', renotify: true,
        vibrate: [300, 120, 300, 120, 500], icon: ICON, badge: ICON, data: { url: './#treino' }
      });
    }));
  } else if (d.type === 'rest-cancel') {
    restGen++;
    event.waitUntil(closeTag('rest-live'));
  } else if (d.type === 'rest-bg') {
    event.waitUntil(self.registration.showNotification('Descanso em andamento', {
      body: d.body || 'Toque para voltar ao treino.', tag: 'rest-live', silent: true, icon: ICON, badge: ICON,
      timestamp: d.end || Date.now(), data: { url: './#treino' }
    }));
  } else if (d.type === 'rest-fg') {
    event.waitUntil(closeTag('rest-live').then(() => closeTag('rest-end')).then(() => closeTag('descanso')).then(() => closeTag('descanso-info')));
  } else if (d.type === 'versao') {
    const port = event.ports && event.ports[0];
    if (port) port.postMessage(VERSION);
  }
});
/* Notificação enviada pelo servidor (fim do descanso, teste).
   No iOS 18.4+ a mensagem já vem no formato "declarativo" e o sistema mostra sozinho;
   aqui o service worker mostra a mesma notificação (e cobre as versões antigas). */
self.addEventListener('push', event => {
  let d = {};
  try { d = event.data ? event.data.json() : {}; } catch (e) { d = { corpo: event.data ? event.data.text() : '' }; }
  const n = d.notification || {};
  const nd = n.data || {};
  const tag = n.tag || d.tag || 'descanso';
  const silent = n.silent === true;
  const opts = {
    body: n.body || d.corpo || '', tag, silent, icon: ICON, badge: ICON,
    data: { url: d.url || './#treino', id: nd.id || d.id || null }
  };
  if (!silent) { opts.renotify = true; opts.vibrate = [300, 120, 300, 120, 500]; }
  const titulo = n.title || d.titulo || 'ÁXIS';
  event.waitUntil((async () => {
    let ok = true, erro = '';
    try { await self.registration.showNotification(titulo, opts); }
    catch (e) {
      ok = false; erro = String(e && e.message || e);
      try { await self.registration.showNotification(titulo, { body: opts.body, tag }); ok = true; } catch (e2) { erro += ' | ' + String(e2 && e2.message || e2); }
    }
    if (tag !== 'descanso-info') { await closeTag('descanso-info'); await closeTag('rest-live'); }
    if (FN) {
      try {
        await fetch(FN, { method: 'POST', body: JSON.stringify({ acao: 'recebido', id: opts.data.id, tag, ok, erro, v: VERSION, decl: !!d.web_push }) });
      } catch (e) { /* sem internet */ }
    }
  })());
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const w of wins) { if ('focus' in w) return w.focus(); }
    return self.clients.openWindow((event.notification.data && event.notification.data.url) || './');
  })());
});
