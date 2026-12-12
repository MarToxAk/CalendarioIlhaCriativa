---
phase: 34-edi-o-completa-pela-api-de-ia
plan: 03
subsystem: api-ia
tags: [rails, whatsapp, grupos, sync, admin-ui, api]
status: complete
requires:
  - phase: 34-02
    provides: whatsapp_groups.selected, WhatsappGroup.available_for_divulgacao e Whatsapp::GroupSelection
  - phase: 31
    provides: linha de instancia por cliente e gate de irmas (siblings)
  - phase: 27
    provides: Whatsapp::SyncGroupsJob e o guard de 15 s do botao Sincronizar
provides:
  - "Whatsapp::GroupSyncRequest.call(instance) -> :not_connected | :already_syncing | :started | :enqueue_failed"
  - "POST /api/v1/ai/clients/:id/whatsapp_groups/sync (202/409 sync_in_progress/422/503 enqueue_failed) e meta.sync no GET whatsapp_groups"
  - "PATCH admin update_selection + parcial _selection_form (checkbox por grupo ativo e Salvar selecao)"
  - "Divulgacoes do admin so com grupos ativos e escolhidos + validate :grupos_ativos_e_escolhidos (backstop do model)"
affects: [34-04]
tech-stack:
  added: []
  patterns:
    - "servico compartilhado entre admin e API que devolve simbolo e cada porta mapeia para sua resposta"
    - "estado preso em syncing evitado: falha de enfileiramento volta para idle e libera a chave de cache de 15 s"
key-files:
  created:
    - app/services/whatsapp/group_sync_request.rb
    - app/views/admin/whatsapp_groups/_selection_form.html.erb
  modified:
    - app/controllers/admin/whatsapp_groups_controller.rb
    - app/controllers/api/v1/ai/clients_controller.rb
    - app/controllers/admin/divulgacoes_controller.rb
    - app/models/divulgacao.rb
    - app/views/admin/whatsapp_groups/index.html.erb
    - app/views/admin/whatsapp_groups/show.html.erb
    - app/views/admin/whatsapp_groups/_picker.html.erb
    - app/views/admin/divulgacoes/new.html.erb
    - config/routes.rb
    - docs/api-ia.md
    - test/controllers/api/v1/ai/clients_controller_test.rb
    - test/controllers/admin/whatsapp_groups_controller_test.rb
    - test/controllers/admin/divulgacoes_controller_test.rb
    - test/models/divulgacao_test.rb
key-decisions:
  - "O admin e a IA usam o mesmo Whatsapp::GroupSyncRequest; as mensagens de flash existentes ficaram byte a byte iguais e so :enqueue_failed e novo."
  - "Em :enqueue_failed o servico tambem apaga a chave wa_groups_sync_<instance_name>, para o proximo pedido nao tomar 409 por ate 15 s sem job algum na fila."
  - "meta.sync (syncing, synced_at, error) no GET existente em vez de endpoint de status novo."
  - "update_selection ignora ids marcados fora da pagina e valida page como inteiro antes de redirecionar de volta."
  - "Estado vazio do picker distingue 'ha grupos ativos mas nenhum escolhido' (link Escolher grupos) de 'sem grupos ativos'."
duration: ~40min
completed: 2026-12-12
plan_head_before: c67deddefd575e1b944e72b610594421f740e0a3
plan_head_after: 0ee2c725f8d8f0ae69581353a590c36bc2054d3f
commits: 3
actuals:
  tokens: 45000
  tasks: 3
  commits: 3
---

# Phase 34 Plan 03: Sync de grupos pela IA, escolha no admin e backstop de divulgacao Summary

A IA dispara o sync de grupos pela API com o mesmo guard do botao do admin, o admin ganha checkbox por grupo e Salvar selecao, e nenhuma divulgacao nova sai para grupo inativo ou nao escolhido, seja pelo admin, pela API ou pelo model.

## Tarefas

| Task | Nome | Commit | Arquivos principais |
|------|------|--------|---------------------|
| 1 | Tracer: POST whatsapp_groups/sync pela IA via servico compartilhado e meta.sync | 386f1a7 | group_sync_request.rb, whatsapp_groups_controller (admin), clients_controller (IA), routes.rb, docs |
| 2 | UI admin de escolha de grupos (checkbox e Salvar selecao) | dd76164 | update_selection, _selection_form, index/show, routes.rb |
| 3 | Divulgacoes do admin so com grupos escolhidos + backstop no model | 0ee2c72 | divulgacoes_controller, _picker, new.html.erb, divulgacao.rb |

## O que foi entregue

- **`Whatsapp::GroupSyncRequest`**: guard movido do admin na mesma ordem (conectada, irmas em syncing, cache de 15 s com `unless_exist`, `update!(syncing)`, `perform_later`). Falha ao enfileirar (excecao ou retorno falso) loga, volta para `idle` em melhor esforco e devolve `:enqueue_failed`.
- **API de IA**: `POST .../whatsapp_groups/sync` responde 202 com `{syncing, synced_at, error}`, 409 `sync_in_progress`, 422 `validation_error` (field `base`) e 503 `enqueue_failed`. O GET `whatsapp_groups` traz `meta.sync` com exatamente essas tres chaves (defaults false/nil/nil sem instancia). Rotas de IA sem docs: 16 -> 17, citada na doc; `409 sync_in_progress` na tabela de status.
- **Admin, grupos**: `PATCH update_selection` considera so os ids da pagina (marcados fora dela sao ignorados), grava pelo `Whatsapp::GroupSelection` (tudo ou nada, escopado no cliente da URL) e redireciona para a mesma pagina. A index troca o picker somente leitura pela parcial `_selection_form` (sem "selecionar todos", entao a contagem 25/5 de checkboxes continua valendo); o show ganha o badge "Escolhido para divulgacoes" / "Fora das divulgacoes".
- **Admin, divulgacoes**: `scoped_eligible_groups` usa `available_for_divulgacao`; o picker mostra so grupos ativos e escolhidos, com estado vazio "Nenhum grupo escolhido para divulgacao." e link "Escolher grupos"; o submit fica desabilitado sem grupos disponiveis; POST com grupo desmarcado cai em "Selecao invalida" sem gravar.
- **Model**: `validate :grupos_ativos_e_escolhidos, on: :create` (on: :create para nao impedir cancelar apos o grupo ser desmarcado; testado).

## Verificacao

- Receita local (`tmp/ai_upload_test.sh`, banco `calendario_livia_test_bot`): Task 1 = 63 runs (piso 61); Task 2 = 22 runs (piso 19); Task 3 = 211 runs (piso 205); regressao ampla (api/ai, admin, models, services/whatsapp, jobs whatsapp e divulgacoes, integration) = 555 runs, 2607 assertions, 0 failures, 0 errors, 0 skips.
- Os 5 testes de sync do admin e o teste de 25/5 checkboxes de HEAD passaram sem edicao.
- `ruby -c` e `bin/rubocop` limpos nos arquivos alterados; `bundle exec brakeman --no-pager -q`: 0 warnings (1 ignorada, a de baseline).
- Greps do plano: `Rails.cache.write` fora de comentario no admin = 0; `where(active: true)` fora de comentario em divulgacoes_controller, picker e new.html.erb = 0; rota `update_selection` presente.
- `bin/rails test` no banco padrao nao foi usado (banco de teste de outro usuario do SO); o CI continua sendo a autoridade. A validacao visual da pagina de grupos fica para o human-check do 34-04.

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 2 - Critical] Liberar a chave de cache de 15 s quando o enfileiramento falha**
- **Found during:** Task 1
- **Issue:** o plano manda voltar o estado para idle, mas a chave `wa_groups_sync_<instance_name>` ja tinha sido gravada; sem apaga-la, o proximo pedido (admin ou IA) tomaria 409 "ja em andamento" por ate 15 s sem nenhum job na fila.
- **Fix:** `revert_to_idle` apaga a chave antes de voltar o estado; o teste da IA confirma que um novo pedido logo depois da falha passa (202).
- **Files modified:** app/services/whatsapp/group_sync_request.rb
- **Commit:** 386f1a7

**2. [Rule 2 - Critical] `page` nao numerico no redirect do update_selection**
- **Found during:** Task 2
- **Issue:** repassar `page` bruto ao redirect levaria a index a um erro de paginacao com `page=abc`.
- **Fix:** so repassa `page` se casar `/\A\d+\z/`; teste cobre os dois casos.
- **Files modified:** app/controllers/admin/whatsapp_groups_controller.rb
- **Commit:** dd76164

Observacoes sem desvio de escopo: o estado vazio do picker consulta `active_groups` (escopo existente) em vez de `where(active: true)` para respeitar o grep de verificacao do plano; os testes de cada task foram escritos junto com o codigo e commitados no mesmo commit da task (um commit por task, como o plano pede), sem commits RED separados.

## Issues Encontrados / Falhas

Nenhuma falha. Um comentario antigo em `test/integration/cross_client_isolation_test.rb` ainda cita o nome `scoped_active_groups` (so comentario; nome do metodo agora e `scoped_eligible_groups`), deixado de fora por ser arquivo fora do escopo do plano.

## Known Stubs

Nenhum.

## Threat Flags

Nenhum novo alem do threat_model do plano (T-34-18..T-34-23 mitigados e cobertos por teste; T-34-SC: nenhum pacote instalado, `Gemfile`/`Gemfile.lock` intactos).

## Self-Check: PASSED

- Arquivos criados conferidos; commits 386f1a7, dd76164 e 0ee2c72 sao ancestrais de HEAD; `commits: 3` medido por `git rev-list --count` a partir de `plan_head_before`.
