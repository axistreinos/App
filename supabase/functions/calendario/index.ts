// ÁXIS · função "calendario": entrega o calendário (.ics) de quem tem o link secreto.
// O app de calendário (iPhone, Google Agenda, Outlook) busca este endereço de tempos em tempos.
import { montarCalendario, type Feed } from './ics.ts';

const CHAVE_APP = 'sb_publishable_VgJ5ctbzboJu8qXTYZnWCQ_8ZvKqVIC';

Deno.serve(async req => {
  if (req.method !== 'GET' && req.method !== 'HEAD') return new Response('Método não permitido', { status: 405 });
  const t = new URL(req.url).searchParams.get('t') || '';
  if (!/^[0-9a-f]{64}$/.test(t)) return new Response('Link inválido', { status: 404 });
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/calendario_feed`, {
    method: 'POST',
    headers: { apikey: CHAVE_APP, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_token: t }),
  });
  if (!r.ok) { console.log('feed', r.status, await r.text()); return new Response('Indisponível', { status: 503 }); }
  const feed = await r.json() as Feed | null;
  if (!feed) return new Response('Link inválido ou trocado. Gere um novo no app ÁXIS.', { status: 404 });
  const ics = montarCalendario(feed);
  return new Response(req.method === 'HEAD' ? null : ics, {
    headers: {
      'Content-Type': 'text/calendar; charset=utf-8',
      'Content-Disposition': 'inline; filename="axis.ics"',
      'Cache-Control': 'private, max-age=300',
      'X-Content-Type-Options': 'nosniff',
      'Referrer-Policy': 'no-referrer',
    },
  });
});
