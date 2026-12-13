---
phase: 34-edi-o-completa-pela-api-de-ia
plan: 02
subsystem: api-ia
tags: [rails, whatsapp, grupos, api, selecao]
status: complete
requires:
  - phase: 34-01
    provides: patch de artes, approval_responses e docs/api-ia.md reescrita (base do teste de sincronia)
  - phase: 32-divulga-es-na-api-de-ia
    provides: GET clients/:id/whatsapp_groups e POST /divulgacoes com whatsapp_group_ids
  - phase: 31
    provides: linha de instancia por cliente (isolamento entre irmas de conexao)
provides:
  - "whatsapp_groups.selected (boolean, default true, null false) e WhatsappGroup.available_for_divulgacao"
  - "Whatsapp::GroupSelection#apply (escopo da instancia do cliente, tudo ou nada)"
  - "PATCH /api/v1/ai/clients/:id/whatsapp_groups/:group_id e PATCH /api/v1/ai/clients/:id/whatsapp_groups (lote)"
  - "GET whatsapp_groups com selected=true|false|all e flag selected em cada item"
  - "POST /api/v1/ai/divulgacoes so aceita grupos ativos e escolhidos"
  - "GroupSynchronizer: grupos novos entram com selected false e a escolha nunca e sobrescrita"
affects: [34-03, 34-04]
tech-stack:
  added: []
  patterns:
    - "upsert_all com update_only para proteger uma coluna de escolha do usuario"
    - "servico de selecao tudo ou nada: conta os ids no escopo antes de gravar, dentro de transacao"
key-files:
  created:
    - db/migrate/20261212150000_add_selected_to_whatsapp_groups.rb
    - app/services/whatsapp/group_selection.rb
  modified:
    - app/models/whatsapp_group.rb
    - app/services/whatsapp/group_synchronizer.rb
    - app/serializers/api/v1/ai/whatsapp_group_serializer.rb
    - app/controllers/api/v1/ai/clients_controller.rb
    - app/controllers/api/v1/ai/divulgacoes_controller.rb
    - config/routes.rb
    - db/schema.rb
    - docs/api-ia.md
    - test/controllers/api/v1/ai/clients_controller_test.rb
    - test/controllers/api/v1/ai/divulgacoes_controller_test.rb
    - test/services/whatsapp/group_synchronizer_test.rb
    - test/models/whatsapp_group_test.rb
key-decisions:
  - "active continua sendo 'ainda existe na Evolution'; selected e a escolha de divulgacao (D-10). Default true no banco preserva grupos existentes e os ~40 create! dos testes."
  - "O sync insere grupos novos com selected false e usa update_only [subject announce active synced_at]: o UPDATE do conflito fica identico ao de antes e nunca toca a escolha, nem na reativacao."
  - "Filtro default selected=true no GET para os ids listados continuarem validos em whatsapp_group_ids."
  - "Lote tudo ou nada: ids fora de active_groups da instancia do cliente -> 404 antes de gravar; teto de 500 ids; escalar no lugar da lista conta como ausencia."
duration: ~30min
completed: 2026-12-12
plan_head_before: 1fece3f781c4691d5c93634855acf2d69dcd87c0
plan_head_after: 2e8f77423f162f5ca3b62eacb007af7b4648ce21
commits: 2
actuals:
  tokens: 30000
  tasks: 2
  commits: 2
---

# Phase 34 Plan 02: Escolha de grupos de WhatsApp pela API de IA Summary

Coluna `whatsapp_groups.selected` com marcar/desmarcar um grupo ou um lote pela API de IA, filtro `selected` na listagem, agendamento de divulgacao restrito a grupos ativos e escolhidos, e sync que traz grupos novos desmarcados sem nunca sobrescrever a escolha.

## Tarefas

| Task | Nome | Commit | Arquivos principais |
|------|------|--------|---------------------|
| 1 | Tracer: PATCH desmarca um grupo e o POST /divulgacoes passa a recusa-lo | 6ffb94a | migracao, whatsapp_group.rb, group_selection.rb, clients_controller, divulgacoes_controller, routes.rb, docs |
| 2 | Filtro selected, selecao em lote e sync com update_only | 2e8f774 | clients_controller, group_synchronizer.rb, routes.rb, docs, testes |

## O que foi entregue

- **Migracao reversivel** `selected boolean default true null false`; `db:migrate:redo STEP=1` deixa o `schema.rb` identico; diff do schema desde b367cb4 = 3 linhas adicionadas, 1 removida (version, coluna `source` do 34-01 e coluna `selected`).
- **`WhatsappGroup.available_for_divulgacao`** (`active` e `selected`): fonte unica de grupo elegivel, usada agora pelo POST /divulgacoes da IA (o admin e o backstop do model sao do 34-03).
- **`Whatsapp::GroupSelection`**: sempre sobre `instance.whatsapp_groups.active_groups`; conta os ids encontrados e levanta `RecordNotFound` antes de gravar; `update_all` em transacao com `updated_at` explicito.
- **PATCH unitario** (`selected` estrito true/false/"true"/"false", `group_id` por regex) e **PATCH em lote** (`selected_ids`/`unselected_ids`; 400 para id nao numerico, listas vazias, sobreposicao e mais de 500 ids; 404 tudo ou nada).
- **GET `whatsapp_groups`**: `selected=true|false|all` (default true), 400 para outro valor (inclusive Array/Hash), flag `selected` em cada item.
- **GroupSynchronizer**: `selected: false` em `row_for` (so vale no INSERT) e `update_only: %i[subject announce active synced_at]`.
- **Docs**: item de grupo com `selected`, os dois PATCH, parametro `selected` do GET, grupos novos do sync chegam desmarcados, linha de `whatsapp_group_ids` com "nao escolhido".

## Verificacao

- Receita local (`tmp/ai_upload_test.sh`, banco `calendario_livia_test_bot`): Task 1 = 76 runs (piso 75); Task 2 = 71 runs (piso 68); regressao ampla (api/ai, admin whatsapp_groups e divulgacoes, models, services/whatsapp, jobs whatsapp e divulgacoes) 404 runs, 0 failures, 0 errors, 0 skips.
- `ruby -c` e `bin/rubocop` limpos nos arquivos alterados; `bundle exec brakeman --no-pager -q`: 0 warnings (1 ignorada, a de baseline).
- Rotas de IA sem docs: 14 -> 16; ambas citadas na doc (teste de sincronia verde).
- Provas por `bin/rails runner` em transacao com rollback: desmarcar via `GroupSelection` tira o grupo do escopo; sync de um grupo conhecido (escolhido) e um novo deixa o conhecido `true` e o novo `false`.
- `bin/rails test` no banco padrao nao foi usado (banco de teste de outro usuario do SO); o CI continua sendo a autoridade.

## Deviations from Plan

None - plan executed exactly as written.

Observacoes menores (sem desvio de escopo): o filtro `selected` foi implementado no mesmo commit da Task 2 como o plano manda, e o teste da Task 1 de "ponta a ponta" confirma tambem que um grupo ainda escolhido continua agendavel. Um erro de ordenacao na expectativa de um teste meu (nome "Desmarcado" antes de "Escolhido") foi corrigido no proprio teste antes do commit.

## Issues Encontrados / Falhas

Nenhuma falha. O banco de teste pessoal reporta `schema_migrations` em 20261212140000, mas o `test_helper` carrega o schema atual (a coluna `selected` existe nos testes); nao e problema.

## Known Stubs

Nenhum.

## Threat Flags

Nenhum novo alem do threat_model do plano (T-34-11..T-34-17 mitigados e cobertos por teste; T-34-SC: nenhum pacote instalado, `Gemfile`/`Gemfile.lock` intactos).

## Self-Check: PASSED

- Arquivos criados conferidos; commits 6ffb94a e 2e8f774 sao ancestrais de HEAD; `commits: 2` medido por `git rev-list --count` a partir de `plan_head_before`.
