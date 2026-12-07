# E-mails do ÁXIS (Supabase Auth)

Modelos com a cara do app para colar no painel do Supabase: **Authentication → Emails → Templates**.
Antes, é preciso ligar um SMTP próprio em **Authentication → Emails → SMTP Settings**: sem ele o Supabase só entrega e-mail para a equipe do projeto e não deixa editar os modelos.

| Modelo no painel | Assunto | Arquivo |
| --- | --- | --- |
| Confirm signup | Confirme seu e-mail · ÁXIS | `confirmar-cadastro.html` |
| Reset password | Sua nova senha do ÁXIS | `redefinir-senha.html` |
| Change email address | Confirme seu novo e-mail · ÁXIS | `trocar-email.html` |

O de confirmação muda o texto sozinho quando a pessoa veio de um convite de personal (`{{ .Data.convite_personal }}`) e usa o nome digitado no cadastro (`{{ .Data.nome }}`).
