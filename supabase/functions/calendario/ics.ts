// Monta o calendário (.ics) do ÁXIS: dias de treino previstos, treinos feitos e avaliações.

export type Sessao = { id: string; data: string; treino: string; inicio?: string | null; dur?: string | null };
export type Aluno = {
  id: string; nome: string; proprio: boolean;
  agenda: { dias: number[]; hora: string; duracao: number } | null;
  treinos: { id: string; nome: string }[];
  sessoes: Sessao[];
  avaliacoes: string[];
};
export type Feed = { nome: string; papel: string; hoje: string; alunos: Aluno[] };

const APP = 'https://mpalu03.github.io/meus-treinos/';
const TZ = 'America/Sao_Paulo';
const SEMANAS = 8;
const te = new TextEncoder();

const pad = (n: number) => String(n).padStart(2, '0');
const esc = (s: string) => String(s).replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n');

// Linhas de até 75 bytes (regra do formato), sem quebrar letras acentuadas
function dobrar(linha: string): string {
  if (te.encode(linha).length <= 75) return linha;
  const out: string[] = [];
  let atual = '', bytes = 0, limite = 75;
  for (const ch of linha) {
    const b = te.encode(ch).length;
    if (bytes + b > limite) { out.push(atual); atual = ''; bytes = 0; limite = 74; }
    atual += ch; bytes += b;
  }
  out.push(atual);
  return out.join('\r\n ');
}

const utc = (ms: number) => {
  const d = new Date(ms);
  return `${d.getUTCFullYear()}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}T${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}Z`;
};
const diaLocal = (ms: number) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(ms));
const compacto = (iso: string) => iso.replace(/-/g, '');
function somaDias(iso: string, n: number): string {
  const [y, m, d] = iso.split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d + n));
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}
const semana = (iso: string) => { const [y, m, d] = iso.split('-').map(Number); return new Date(Date.UTC(y, m - 1, d)).getUTCDay(); };
function localHora(iso: string, hhmm: string, somaMin = 0): string {
  const [h, mi] = hhmm.split(':').map(Number);
  const tot = h * 60 + mi + somaMin;
  const dia = somaDias(iso, Math.floor(tot / 1440)), r = ((tot % 1440) + 1440) % 1440;
  return `${compacto(dia)}T${pad(Math.floor(r / 60))}${pad(r % 60)}00`;
}

type Evento = { uid: string; linhas: string[] };

export function montarCalendario(feed: Feed, agora = Date.now()): string {
  const personal = feed.papel === 'personal';
  const eventos: Evento[] = [];
  const stamp = utc(agora);
  for (const a of feed.alunos || []) {
    const quem = a.proprio ? '' : `${a.nome} · `;
    const nomeT = (id: string) => (a.treinos.find(t => t.id === id) || { nome: '' }).nome;
    const rotulo = (id: string) => `Treino ${id}${nomeT(id) ? ` · ${nomeT(id)}` : ''}`;
    const feitos = new Set<string>();

    for (const s of a.sessoes || []) {
      feitos.add(s.data);
      const ini = Number(s.inicio), dur = Math.min(300, Math.max(10, Number(s.dur) || 60));
      const l = [`SUMMARY:${esc(`✓ ${quem}${rotulo(s.treino)}`)}`, `DESCRIPTION:${esc('Treino registrado no ÁXIS.')}`];
      if (ini && diaLocal(ini) === s.data) l.push(`DTSTART:${utc(ini)}`, `DTEND:${utc(ini + dur * 60000)}`);
      else l.push(`DTSTART;VALUE=DATE:${compacto(s.data)}`, `DTEND;VALUE=DATE:${compacto(somaDias(s.data, 1))}`);
      eventos.push({ uid: `s-${s.id}@axis`, linhas: l });
    }

    const ag = a.agenda;
    if (ag && Array.isArray(ag.dias) && ag.dias.length) {
      const ids = a.treinos.map(t => t.id);
      const ult = (a.sessoes || []).slice().sort((x, y) => (x.data < y.data ? -1 : 1)).pop();
      let prox = ids.length ? ((ult ? ids.indexOf(ult.treino) : -1) + 1) % ids.length : -1;
      for (let i = 0; i < SEMANAS * 7; i++) {
        const dia = somaDias(feed.hoje, i);
        if (!ag.dias.includes(semana(dia)) || feitos.has(dia)) continue;
        const tid = prox >= 0 ? ids[prox] : null;
        if (prox >= 0) prox = (prox + 1) % ids.length;
        const l = [
          `SUMMARY:${esc(`${quem}${tid ? rotulo(tid) : 'Treino'}`)}`,
          `DTSTART;TZID=${TZ}:${localHora(dia, ag.hora)}`,
          `DTEND;TZID=${TZ}:${localHora(dia, ag.hora, ag.duracao || 60)}`,
          `DESCRIPTION:${esc(`${a.proprio ? 'Treino do dia' : `Treino de ${a.nome}`}. Abra o ÁXIS para registrar: ${APP}`)}`,
          `URL:${APP}#treino`,
        ];
        if (a.proprio) l.push('BEGIN:VALARM', 'ACTION:DISPLAY', `DESCRIPTION:${esc(tid ? rotulo(tid) : 'Treino')}`, 'TRIGGER:-PT30M', 'END:VALARM');
        eventos.push({ uid: `p-${a.id}-${compacto(dia)}@axis`, linhas: l });
      }
    }

    for (const v of a.avaliacoes || []) {
      eventos.push({
        uid: `a-${a.id}-${compacto(v)}@axis`,
        linhas: [`SUMMARY:${esc(`Avaliação física${a.proprio ? '' : ` · ${a.nome}`}`)}`, `DTSTART;VALUE=DATE:${compacto(v)}`, `DTEND;VALUE=DATE:${compacto(somaDias(v, 1))}`],
      });
    }
  }

  const linhas = [
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//AXIS//Treinos//PT-BR', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH',
    `X-WR-CALNAME:${esc(personal ? 'ÁXIS · Alunos' : 'ÁXIS · Treinos')}`, `X-WR-TIMEZONE:${TZ}`,
    'REFRESH-INTERVAL;VALUE=DURATION:PT1H', 'X-PUBLISHED-TTL:PT1H',
    'BEGIN:VTIMEZONE', `TZID:${TZ}`, 'BEGIN:STANDARD', 'DTSTART:19700101T000000', 'TZOFFSETFROM:-0300', 'TZOFFSETTO:-0300', 'TZNAME:-03', 'END:STANDARD', 'END:VTIMEZONE',
  ];
  for (const e of eventos) linhas.push('BEGIN:VEVENT', `UID:${e.uid}`, `DTSTAMP:${stamp}`, ...e.linhas, 'END:VEVENT');
  linhas.push('END:VCALENDAR');
  return linhas.map(dobrar).join('\r\n') + '\r\n';
}
