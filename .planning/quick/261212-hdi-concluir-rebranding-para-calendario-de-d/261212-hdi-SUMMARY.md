---
phase: quick/261212-hdi-concluir-rebranding-para-calendario-de-d
plan: 1
subsystem: rebranding / deploy / evolution
tags: [rebranding, APP_HOST, config.hosts, database.yml, storage.yml, seeds, whatsapp_instance, evolution]
status: complete
requires: []
provides:
  - "host público configurável via APP_HOST (config.hosts + links de e-mail), com fallback no host de CORS_ORIGINS"
  - "nomes de banco/usuário/bucket via ENV com default legado; senha com fallback legado"
  - "seed idempotente que renomeia o admin legado"
  - "prefixo Evolution novo (divulgacoes_client_) com compatibilidade para nome legado gravado"
  - "README: seção Rebranding com tabela de identificadores legados e migração"
affects: [production.rb, docker-compose.yml, database.yml, storage.yml, db/seeds.rb, WhatsappInstance]
key-files:
  created: []
  modified:
    - config/environments/production.rb
    - docker-compose.yml
    - .env.example
    - deploy/Caddyfile
    - config/database.yml
    - config/storage.yml
    - config/deploy.yml
    - Dockerfile
    - README.md
    - db/seeds.rb
    - app/models/whatsapp_instance.rb
    - app/services/evolution.rb
    - test/models/whatsapp_instance_test.rb
    - test/services/evolution/instance_provisioner_test.rb
key-decisions:
  - "Decisões externas (domínio novo, e-mail do admin, nome real do banco) viram placeholder/ENV com default que preserva o comportamento atual"
  - "name: do compose, bancos, usuário, bucket e prefixo Evolution legado ficam como estão (dado persistido), documentados no README"
  - "evolution_name_for passa a fazer 1 consulta indexada (match exato client_id + nome legado do próprio id); chamadores não mudaram"
metrics:
  started: 2026-12-12T15:44:00Z
  completed: 2026-12-12
  duration: ~1 sessão
actuals:
  tokens: 20000
  tasks: 3
  commits: 5
plan_head_before: 5421acc8805eb1ed3b4f1c0ffa32921b8d3c621c
plan_head_after: fafc31f8a623708d54a2af1d7aaae8a83e13bc63
---

# Phase quick/261212-hdi Plan 1: Concluir rebranding para Calendário de Divulgações Summary

Host público via `APP_HOST` (lista nunca vazia, fallback no host de `CORS_ORIGINS`), nomes de banco/bucket configuráveis com default legado, seed que renomeia o admin sem criar outro e prefixo Evolution novo que respeita o nome legado já gravado — tudo sem mudar o comportamento efetivo de um redeploy sem variável nova.

## Commits

| # | Hash | Mensagem |
|---|------|----------|
| 0 | cc8dad2 | chore: rebranding visual pré-existente (views, logo, manifest, módulo, migration agency_name) |
| 1 | 135717d | feat: host público configurável via APP_HOST |
| 2 | 2767426 | feat: nomes de banco/bucket via ENV com default legado, Kamal/Dockerfile renomeados, migração documentada |
| 3 | d4cfacc | feat: seed renomeia o admin legado e prefixo Evolution novo com compatibilidade |
| 4 | fafc31f | test: prefixo/e-mail novos nos testes + cobertura do nome legado |

## O que foi feito

**Task 1 (tracer) — APP_HOST**
- `production.rb`: `app_hosts` = `APP_HOST` (vírgulas) -> host da 1ª origin de `CORS_ORIGINS` -> `build.invalid` só com `SECRET_KEY_BASE_DUMMY` -> `raise` em pt-BR. `config.hosts = app_hosts` e `default_url_options[:host] = app_hosts.first`. A lista nunca fica vazia (T-hdi-01).
- Compose: `APP_HOST: ${APP_HOST:-}` em `web` e `jobs`; `.env.example` e `deploy/Caddyfile` (`{$APP_HOST}`) com o placeholder `calendario.SEU-DOMINIO.com.br`. Nenhum arquivo versionado tem mais o host antigo (o `git grep` por `ilhacriativa.autopyweb` retorna 1 = nenhuma ocorrência).

**Task 2 — identificadores legados**
- `database.yml`: `POSTGRES_DB`/`POSTGRES_USER` com default legado nas 4 bases de produção; senha = `CALENDARIO_DIVULGACOES_DATABASE_PASSWORD` com fallback `CALENDARIO_LIVIA_DATABASE_PASSWORD`. `storage.yml`: `S3_BUCKET` com default legado.
- Compose: `name:` intocado (com comentário de NÃO renomear), `POSTGRES_DB`/`POSTGRES_USER` com default legado em db/web/jobs e no healthcheck, chave de senha nova, `S3_BUCKET`.
- `config/deploy.yml` e `Dockerfile` renomeados para `calendario_divulgacoes` (Kamal não é o deploy em uso, comentado).
- README: título + seção "Rebranding — identificadores legados e migração".

**Task 3 — Admin e Evolution**
- `db/seeds.rb`: com `ADMIN_EMAIL` renomeia o MESMO usuário legado (senha/sessões intactas); sem ele mantém o legado; recusa se o alvo já é de outro usuário; banco novo cria admin com `ADMIN_EMAIL` ou placeholder `.example`.
- `WhatsappInstance`: `INSTANCE_NAME_PREFIX`, `LEGACY_INSTANCE_NAME_PREFIX`, `legacy_evolution_name_for`; `evolution_name_for` devolve o nome legado só se o próprio cliente tem linha gravada com ele (match exato, T-26-07). `webhook_secret_for`, `shareable_targets`, provisioner e controller não foram alterados.
- Testes: substituições mecânicas + 4 testes novos no model e 2 no provisioner.

## Verificação (por inspeção, sem `bin/rails test`)

- Os 3 blocos `<automated>` do plano saíram com 0 (Task 1: OK-COMPOSE-APP_HOST, OK-APP_HOST, OK-FALLBACK, OK-BUILD; Task 2: OK-COMPOSE-LEGADO, OK-COMPOSE-ENV, OK-DB-LEGADO, OK-DB-ENV, OK-DEV-DB-BUCKET; Task 3: gates estáticos + `ruby -c` + OK-SEED + OK-EVO).
- Os probes de seed/Evolution rodaram no banco de desenvolvimento dentro de transação com rollback; conferido depois que o admin legado continua lá e nenhum cliente "Probe rebranding hdi" restou.
- `bin/rails test` NÃO foi executado (banco de teste de outro usuário do SO); os testes novos/alterados dependem do CI.

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 3 - Blocking] `git add public/logo-livia.svg` falhou no Passo 0**
- **Found during:** Task 1, Passo 0
- **Issue:** o rename já estava staged e o caminho antigo não existe mais no working tree, então o `git add` com os dois caminhos abortou.
- **Fix:** adicionei só `public/logo.svg` (o rename `R100 logo-livia.svg -> logo.svg` já estava no índice).
- **Commit:** cc8dad2

**2. [Rule 3 - Blocking] Arquivo de teste fora de `files_modified`**
- **Found during:** Task 3, Parte D
- **Issue:** `test/integration/cross_client_isolation_test.rb` tinha `livia_client_` e `@ilhacriativa.com.br`, mas não estava na lista do plano; o gate `git grep -i livia -- test` exigiria 0 ocorrências.
- **Fix:** incluído na substituição mecânica (a lista vem de `git grep -l`, como o plano prescreve).
- **Commit:** fafc31f

Fora isso, o plano foi executado como escrito.

## Known Stubs

Nenhum. `calendario.SEU-DOMINIO.com.br` e `admin@calendario-divulgacoes.example` são placeholders intencionais (decisão externa), listados nas pendências abaixo.

## Threat Flags

Nenhum.

## Pendências externas (decisão/ação fora do código)

1. **Domínio novo:** definir o domínio + DNS + proxy (nginx-proxy-manager) e setar `APP_HOST` / `CORS_ORIGINS` / `EVOLUTION_WEBHOOK_BASE_URL` no Portainer. Manter o domínio antigo em `APP_HOST` (listar novo e antigo) e no proxy até reapontar os webhooks das instâncias Evolution existentes (cada uma guarda a URL do momento em que foi criada/adotada).
2. **Admin:** definir o e-mail novo, rodar `ADMIN_EMAIL=... bin/rails db:seed` no container `web` e avisar o admin do novo login (senha inalterada). Até lá o login continua o legado.
3. **Banco/usuário em produção:** confirmar o nome real (os defaults legados preservam o atual). Migração opcional documentada no README (`ALTER DATABASE/ROLE ... RENAME`, app parado).
4. **Volumes/projeto do compose e bucket S3:** mantidos com nome legado; migração opcional documentada no README.
5. **Migration `20261212120000`** (rename do `agency_name` default) roda no próximo deploy via `db:prepare` do entrypoint do `web`.
6. **Testes novos/alterados não foram executados localmente** (limitação de ambiente); validar no CI.
7. **Artefatos não commitados de propósito:** `.planning/state.json`, `public/assets/` e `.planning/phases/32-divulga-es-na-api-de-ia/.gitkeep` continuam untracked. Este SUMMARY e a alteração em `.planning/STATE.md` ficam para o orquestrador commitar.

## Self-Check: PASSED

- Commits cc8dad2, 135717d, 2767426, d4cfacc, fafc31f existem na branch `planning/phase-33-upload-ia`.
- Arquivos-chave presentes: `config/environments/production.rb`, `db/seeds.rb`, `app/models/whatsapp_instance.rb`, `README.md` (seção Rebranding), `deploy/Caddyfile` (`{$APP_HOST}`).
