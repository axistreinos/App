# ÁXIS · Meus treinos

App de treino para celular (PWA) com dois ambientes:

- **Personal:** lista de alunos, ficha de cada um, treinos registrados, evolução, avaliação física (medidas e fotos), recados e convite por link.
- **Aluno:** ficha montada pelo personal, registro de carga por série, cronômetro de descanso com aviso, fotos e vídeos de cada exercício ("Como fazer"), calendário, recordes, peso corporal, evolução em PDF comentários nos treinos, repetições feitas em cada série, dias de treino no calendário do celular e descanso pelo app Relógio do iPhone.

Acesse: https://mpalu03.github.io/meus-treinos/

## Instalar na tela inicial

- **iPhone (Safari):** abra o link, toque em Compartilhar e depois em "Adicionar à Tela de Início".
- **Android (Chrome):** abra o link, toque no menu ⋮ e depois em "Instalar app" (ou "Adicionar à tela inicial").

Depois da primeira abertura o app funciona sem internet.

## Contas e dados

Login e sincronização usam o [Supabase](https://supabase.com) (projeto `qlksntoamjutmycrqidf`). O app funciona sem internet: o que for registrado offline fica numa fila e é enviado quando a conexão volta.

- **Administrador (login mestre):** conta sem treinos que vê todos os personais e os alunos de cada um, cadastra novos personais e bloqueia ou libera o acesso deles. Entra com **usuário e senha** (usuário `admin`), sem e-mail de ninguém: é uma conta compartilhada, e quem estiver nela troca a senha em **Conta → Trocar senha**. Por dentro, o usuário vira o e-mail interno `admin@axis.example.com`, listado na tabela `admins` (só por SQL).
- **Personal:** o administrador cadastra o nome e o e-mail; a pessoa cria a conta com esse e-mail e já entra como personal (se já tinha conta, vira personal na hora). Personal bloqueado perde o acesso aos alunos, sem apagar nada.
- O personal cadastra o aluno e envia o convite (link ou código). Ao criar a conta pelo link, a conta do aluno já fica ligada à ficha.
- Quem pode ver e alterar o quê é garantido pelas regras do banco (Row Level Security), em `supabase/schema.sql`. O aluno só vê os próprios dados; só o personal dele altera a ficha e as avaliações.
- `config.js` tem só a URL e a chave **publicável** do projeto, feitas para ficar no app. A chave secreta (service_role) nunca entra aqui.
- Sem `config.js`, o app volta ao modo antigo: tudo salvo só no celular.

### Aviso do fim do descanso (notificação)

Com o app fechado ou o celular bloqueado, o celular pausa o app e o cronômetro dele para. Por isso o aviso vem do servidor:

1. Ao começar o descanso, o app agenda um aviso na tabela `avisos` (o horário é calculado pelo relógio do servidor).
2. A cada 2 segundos, um job do banco (`pg_cron`) procura avisos vencidos e chama a função `descanso` (`pg_net`).
3. A função envia a notificação (Web Push) para o celular que agendou.

As mensagens vão no formato Declarative Web Push (iOS 18.4+): o próprio sistema mostra a notificação mesmo se o service worker não rodar, e o service worker confirma o recebimento no log da função. Ao sair do app no meio do descanso, chega também uma notificação silenciosa com a hora em que ele acaba.

Se o app estiver na tela perto do fim, o aviso é cancelado e quem toca é o alarme do próprio app. Ao sair do app durante o descanso, o aviso é reenviado por `sendBeacon`, caso ainda não exista.

- No iPhone, precisa do iOS 16.4 ou mais novo e do app aberto pelo ícone da tela inicial.
- A chave privada de envio (VAPID) foi gerada dentro do Supabase e fica no Vault (`axis_vapid`). No app e na função vai só a chave pública.
- Arquivos: `supabase/avisos.sql` (tabelas, regras e jobs) e `supabase/functions/descanso/` (envio).

### Registro do treino

Cada exercício é uma tabela de séries no estilo dos apps de treino mais usados: **Série · Anterior · Kg · Reps · ✓**. A coluna "Anterior" mostra o que foi feito na última vez (tocar nela copia os valores). Os campos vazios mostram uma sugestão (a série anterior de hoje ou a última vez); ao concluir a série com ✓, a sugestão vira o valor e o descanso começa. Dá para adicionar ou tirar séries e abrir uma observação por exercício. O descanso fica numa barra acima do menu, com −15, +15 e Pular.

### Fotos e vídeos dos exercícios

Na ficha do aluno (ou no editor), cada exercício tem **Pôr fotos e vídeos**: o personal tira uma foto, grava um vídeo curto ou escolhe da galeria (várias de uma vez), e pode colar um link do YouTube ou do Instagram, que toca dentro do app. A primeira mídia vira a capa (dá para trocar). O aluno vê a capa na lista do treino e no cartão do treino em andamento; tocando nela abre o **Como fazer**, com as fotos e vídeos lado a lado, a prescrição e a dica do personal.

Fotos são reduzidas para até 1600 px antes do envio; vídeos até 50 MB (recomendado: até uns 30 segundos), com capa tirada do próprio vídeo. Tudo fica no bucket privado `exercicios` do Supabase, na pasta do personal, e só ele e os alunos dele conseguem abrir (endereços assinados de 7 dias). As fotos ficam guardadas no celular para abrir sem internet na academia; vídeos precisam de conexão.

### Calendário do celular

Cada aluno pode ter dias e horário de treino (definidos por ele ou pelo personal). Em **Perfil** (aluno) ou **Conta** (personal), "Conectar calendário" gera um link secreto que o iPhone, o Google Agenda ou o Outlook assinam. O aluno vê os dias previstos (na ordem da ficha, com lembrete 30 minutos antes), os treinos feitos e as avaliações; o personal vê o mesmo de todos os alunos. Gerar um link novo desliga o antigo.

### Descanso no Relógio do iPhone

Em **Ajustes deste celular → Onde contar o descanso**, a opção "No app Relógio do iPhone" faz o app abrir o atalho **Descanso AXIS** (criado uma vez no app Atalhos, com a ação "Iniciar Timer"), que liga o timer do Relógio com o tempo do descanso. O timer aparece na tela bloqueada e toca o alarme do Relógio.

Os arquivos SQL rodam nesta ordem: `schema.sql`, `avisos.sql`, `admin.sql`, `calendario.sql`, `midia.sql`, `seguranca.sql`, `convite_personal.sql`.

### Convite de personal pelo WhatsApp

Em **Personais → + Novo personal**, o admin informa só o nome (o e-mail é opcional) e recebe um link `…/#personal-CÓDIGO` para mandar pelo WhatsApp. A pessoa abre o link, cria a conta com o e-mail dela e confirma o e-mail: na confirmação a conta vira personal sozinha. Quem já tem conta abre o link logado e vira personal na hora (com e-mail confirmado). O link vale 14 dias, serve para uma pessoa só e aparece no painel até ser usado (dá para reenviar, cancelar ou gerar outro).

### E-mails com a cara do app

Os modelos de confirmação de cadastro, nova senha e troca de e-mail estão em `supabase/emails/` (veja o LEIA-ME de lá). Para os e-mails chegarem a qualquer pessoa, o Supabase precisa de um SMTP próprio (Resend, Brevo…); sem isso ele só entrega para a equipe do projeto.

### Segurança

- **Banco:** toda tabela tem regras de acesso (RLS); visitante sem login não lê nada; limites de tamanho em tudo o que o usuário grava; código de convite com no máximo 10 erros por hora; papel de personal ou admin só vale com o e-mail confirmado (`seguranca.sql`).
- **Acessos:** cada login fica registrado por 90 dias (`acessos`). Personal ou admin entrando de aparelho e rede novos, muitos logins seguidos ou o mesmo IP em várias contas viram alerta para o administrador (notificação e cartão em **Conta → Segurança**).
- **Tela:** política de conteúdo (CSP) no `index.html` só deixa rodar o script do próprio app e só conversa com o Supabase; o app não abre dentro de moldura de outro site; dados de outras contas são limpos antes de aparecer na tela.
- **Depois de mudar o script do `index.html`**, rode `python3 tools/atualizar-csp.py` (recalcula o hash do CSP; sem isso o navegador bloqueia o app).
- **No painel do Supabase:** manter "Confirm email" ligado, senha mínima de 8 caracteres, expiração de e-mail de 1 hora (padrão) e revisar os limites em Authentication → Rate Limits.

Configuração no painel do Supabase: **Authentication → URL Configuration → Site URL** = `https://mpalu03.github.io/meus-treinos/`.

## Estrutura

| Arquivo | O que é |
| --- | --- |
| `index.html` | O app inteiro (HTML, CSS e JavaScript) |
| `sw.js` | Service worker: guarda o app para uso offline |
| `manifest.webmanifest` | Nome, cores e ícones do app instalado |
| `config.js` | Endereço e chave publicável do Supabase |
| `supabase/schema.sql` | Tabelas, regras de acesso (RLS) e funções do banco |
| `supabase/avisos.sql` | Notificação de fim do descanso: inscrições, avisos e jobs |
| `supabase/admin.sql` | Conta de administrador, cadastro e bloqueio de personais |
| `supabase/calendario.sql` | Dias de treino e link secreto do calendário |
| `supabase/midia.sql` | Fotos e vídeos dos exercícios: bucket privado e quem pode ver |
| `supabase/convite_personal.sql` | Convite de personal por link (WhatsApp), sem e-mail |
| `supabase/emails/` | Modelos dos e-mails de cadastro, senha e troca de e-mail |
| `supabase/seguranca.sql` | Reforço de segurança: permissões, limites, convite, acessos e alertas |
| `tools/atualizar-csp.py` | Recalcula o hash do CSP depois de mudar o script do app |
| `supabase/functions/calendario/` | Gera o calendário (.ics) para iPhone, Google Agenda e Outlook |
| `supabase/functions/descanso/` | Função que envia as notificações (Web Push, sem dependências) |
| `vendor/supabase-2.118.0.js` | supabase-js 2.118.0 (login e banco) |
| `vendor/jspdf.umd.min.js` | jsPDF 2.5.1, gera os PDFs de evolução |
| `fonts/` | Cormorant Garamond e Jost (SIL Open Font License) |
| `icons/` | Ícones do app |

Ao alterar arquivos fixos (fontes, ícones, bibliotecas, `config.js`), troque `VERSION` em `sw.js` para os celulares baixarem a versão nova.
