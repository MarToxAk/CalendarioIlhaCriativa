---
phase: 34-edi-o-completa-pela-api-de-ia
verified: 2026-12-12T17:30:00Z
status: human_needed
score: 10/11 must-haves verified
covered_files:
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-01-PLAN.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-01-SUMMARY.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-02-PLAN.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-02-SUMMARY.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-03-PLAN.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-03-SUMMARY.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-04-PLAN.md
  - .planning/phases/34-edi-o-completa-pela-api-de-ia/34-04-SUMMARY.md
  - app/controllers/admin/divulgacoes_controller.rb
  - app/controllers/admin/whatsapp_groups_controller.rb
  - app/controllers/api/v1/ai/approval_responses_controller.rb
  - app/controllers/api/v1/ai/artes_controller.rb
  - app/controllers/api/v1/ai/clients_controller.rb
  - app/controllers/api/v1/ai/divulgacoes_controller.rb
  - app/models/approval_response.rb
  - app/models/arte.rb
  - app/models/divulgacao.rb
  - app/models/whatsapp_group.rb
  - app/services/whatsapp/group_selection.rb
  - app/services/whatsapp/group_sync_request.rb
  - app/services/whatsapp/group_synchronizer.rb
  - config/routes.rb
  - db/schema.rb
  - docs/api-ia.md
covered_digest: "v4:sha256:a6ab7134eab1989b079ddf46f9b60e97b2b5f903e9d8016e8c0149402dff52db"
behavior_unverified: 1
overrides_applied: 0
behavior_unverified_items:
  - truth: "As corridas entre PATCH da arte, criacao de divulgacao, sync de grupos e formulario do admin sao serializadas pelos locks FOR UPDATE (WR-01, WR-03, WR-04)"
    test: "Com duas conexoes reais ao banco (ou duas requisicoes simultaneas em staging), disparar PATCH /artes/:id (troca de legenda) e POST /divulgacoes sobre a mesma arte aprovada; e PATCH em lote de grupos junto com POST .../whatsapp_groups/sync."
    expected: "Exatamente uma das portas vence: ou o PATCH recebe 422 (ja ha divulgacao) ou o POST recebe 422 (arte voltou para pending); nunca existe divulgacao agendada sobre arte pending. No lote de grupos, ou todos os ids sao gravados ou 404 sem nenhuma alteracao."
    why_human: "O teste transacional do Rails usa uma unica conexao; a corrida e simulada por subscriber de sql.active_record e pela ordem das consultas (FOR UPDATE antes do INSERT). Presenca e ordem do lock estao provadas, mas a disputa real entre conexoes nao e exercitada."
human_verification:
  - test: "Painel admin de grupos: cliente com WhatsApp conectado, abrir 'Grupos do WhatsApp', desmarcar um grupo, clicar 'Salvar selecao'; abrir 'Nova divulgacao' do mesmo cliente; depois desmarcar todos os grupos da pagina e abrir 'Nova divulgacao' de novo."
    expected: "Aviso 'Selecao de grupos salva...', checkbox desmarcado apos o reload, grupo desmarcado ausente do formulario de divulgacao. Com todos desmarcados: estado vazio 'Nenhum grupo escolhido para divulgacao.' com link 'Escolher grupos' e botao 'Agendar divulgacao' desabilitado. Layout consistente, inclusive em mobile; paginacao preserva a pagina ao salvar."
    why_human: "UI nova sem UI-SPEC; os testes de integracao provam HTML e banco, nao a aparencia nem a usabilidade. Tambem conferir o checkbox com id HTML repetido (IN-05, nao corrigido)."
  - test: "Sync real com cliente de teste: POST /api/v1/ai/clients/<id>/whatsapp_groups/sync com a chave ak_ real; repetir GET .../whatsapp_groups?selected=all ate meta.sync.syncing ser false; disparar um segundo POST logo apos o primeiro."
    expected: "202 no primeiro POST; 409 sync_in_progress no segundo; ao fim meta.sync.synced_at atualizado e error nulo; grupos que ja existiam continuam selected true; grupos novos chegam selected false; grupo que sumiu da Evolution vira inativo."
    why_human: "Exige a Evolution real (fetchAllGroups leva cerca de 40 s), inalcancavel no CI; o cliente HTTP e stubado nos testes."
  - test: "Troca de arquivo no storage real: com um cliente de teste, criar arte com arquivo, depois PATCH multipart /api/v1/ai/artes/<id> com media_file=@outra-imagem.jpg; abrir a media_url; conferir no console do MinIO/S3 que o objeto antigo some em alguns segundos. Repetir com o storage indisponivel (se possivel) para ver o 503."
    expected: "200 com media_source_type 'upload', status 'pending', meta.returned_to_pending true; a nova media_url abre a imagem nova; o objeto antigo e removido pelo PurgeJob; em falha de storage, 503 storage_unavailable e a arte intacta (sem objeto orfao novo no bucket)."
    why_human: "Storage S3/MinIO e worker de jobs de producao nao sao alcancaveis pelo CI (testes usam Disk e stub); as classes Aws:: de STORAGE_FAILURE_CLASSES nunca foram exercitadas."
  - test: "Migration em producao: no deploy, rodar bin/rails db:migrate e comparar antes/depois WhatsappGroup.count com WhatsappGroup.where(selected: true).count e ApprovalResponse.where(source: :client).count com ApprovalResponse.count (bin/rails runner)."
    expected: "Migracoes 20261212140000 e 20261212150000 (e a 20261212120000, se pendente) aplicadas; todos os grupos existentes ficam selected true (contagens iguais) e todas as respostas antigas ficam com source client."
    why_human: "Banco de producao nao e alcancavel daqui; os defaults (true e 0) foram verificados so no schema e no banco de teste."
  - test: "Corridas concorrentes reais (ver behavior_unverified_items): PATCH x POST /divulgacoes na mesma arte, lote de grupos x sync, formulario do admin aberto enquanto a IA desmarca um grupo."
    expected: "Nenhuma divulgacao agendada sobre arte pending; lote de grupos tudo ou nada; grupo desmarcado pela IA e nao tocado pelo admin continua desmarcado apos o admin salvar."
    why_human: "Corrida entre conexoes reais nao e reproduzivel em teste transacional. Observacao adicional: o POST /divulgacoes trava a arte, mas os grupos sao resolvidos antes do lock e nao sao travados; um grupo desmarcado entre o find e o save passa no backstop em memoria. Janela estreita, sem efeito se o humano/IA nao desmarcar grupos no mesmo instante."
---

# Phase 34: Edicao completa pela API de IA - Verification Report

**Phase Goal:** A IA edita e aprova tudo pela API: altera a legenda da arte e troca a imagem (a arte volta para aprovacao), aprova/reprova/reaprova, gerencia divulgacoes e sincroniza grupos do WhatsApp listando os da Evolution para o usuario (ou a IA) escolher quais entram. Reaproveita os endpoints das fases 32 e 33.
**Verified:** 2026-12-12
**Status:** human_needed
**Re-verification:** No - initial verification

Todos os criterios do ROADMAP e as decisoes D-01..D-15 estao presentes, ligados e cobertos por testes que passam. O que impede `passed` sao itens que so um humano ou o ambiente de producao confirmam (UI do admin, Evolution real, storage real, migration em producao, corrida entre conexoes reais). Nenhum gap bloqueante foi encontrado.

## Goal Achievement

### Observable Truths

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | PATCH/PUT `/api/v1/ai/artes/:id` edita caption, title, datas, platform, media_type e external_url; `client_id` e `status` nunca sao aceitos; sem campo = 400; enum invalido = 400 (D-01) | VERIFIED | Rotas `resources :artes, only: [:index,:show,:create,:update]`; `edit_params` (artes_controller.rb:232) sem client_id/status; `enum_param_invalid?`, `render_nothing_to_change`. Testes "PATCH ignora status e client_id", "PATCH sem campos", "platform/media_type invalido", "PUT sinonimo" passam. |
| 2 | Troca de midia por `media_file` multipart troca o arquivo, purga o anterior, respeita arquivo OU link e o limite de tipo/50 MB; upload acontece antes do lock; falha de storage = 503 sem alterar nada (D-01, D-04, WR-05) | VERIFIED (storage real e item humano) | `build_blob`/`upload_blob`/`assign_edit`/`discard_uploaded_blob` (artes_controller.rb:164-198, 255-302); `Arte` `has_one_attached` purga o blob antigo apos o commit. Testes "troca o arquivo e purga o blob antigo (D-04)", "troca link por arquivo", "arquivo e external_url juntos = 422", "PDF disfarcado = 422 sem Blob novo", "signed id = 400", "falha de storage = 503 e arte intacta", "upload ANTES da transacao FOR UPDATE", "invalido nao envia byte" passam. |
| 3 | Editar legenda, link, tipo de midia ou arquivo volta a arte para `pending` mantendo o historico de `approval_responses`; mudar so title/datas/platform nao muda o status (D-02) | VERIFIED | `Arte#content_changed_for_approval?` e `#return_to_pending_if_content_changed` (arte.rb:55-66) chamados dentro do `with_lock`; `meta.returned_to_pending` na resposta. Testes de model (87 linhas novas) e controller "PATCH caption de arte approved volta para pending e mantem o historico", "so de title mantem approved" passam. Decisao documentada: platform/scheduled_on/approval_deadline nao disparam a volta (IN-01 do review, consistente com o texto de D-02 "legenda ou midia" e com o docs/api-ia.md). |
| 4 | Arte em divulgacao agendada, em andamento ou concluida nao e editavel (422 `validation_error`, field `base`); cancelar a divulgacao agendada libera a edicao (D-03) | VERIFIED | `Arte#locked_by_divulgacao?` (arte.rb:73) checado antes do upload e de novo dentro do lock; `EditBlocked` -> 422. Testes "divulgacao agendada retorna 422 e cancelar libera", "em andamento ou concluida = 422", "so cancelada e permitido" passam. |
| 5 | Aprovacao via IA: `POST /artes/:arte_id/approval_responses` (approved/change_requested + comment) reusa o model e seus broadcasts, grava `source: ai`; `GET` historico; `GET /artes/:id`; `POST /artes/:id/mark_revised` (change_requested -> revised); `GET /artes?status=` (D-05..D-08) | VERIFIED | `ApprovalResponsesController` (create com `Arte.lock.find`, `source: :ai`, 422 por `arte_must_be_pending`); `mark_revised` com `NotRevisable`; coluna `approval_responses.source integer default 0 null false` (migration reversivel `add_column` em `change`, presente em db/schema.rb:52). 14 testes do controller de approval_responses, testes de mark_revised e filtro de status passam. Reaprovar = PATCH + novo approval_response, documentado. |
| 6 | Divulgacoes: sem reescrever o motor de envio; lacuna de reagendar fechada como cancelar + criar, documentada; POST/cancel/index/show das fases 32/33 intactos (D-09) | VERIFIED | `app/jobs` sem diff desde `b367cb4`; `docs/api-ia.md` secao "Reagendar" (linhas 106-115) e teste de docs exige o termo; controller de divulgacoes so ganhou o `lock!` e o filtro de grupos escolhidos. Decisao de nao ter PATCH de horario esta alinhada a D-09 ("PATCH so se o model ja suportar sem risco"). |
| 7 | Escolha de grupos modelada sem quebrar `active`: coluna `selected` boolean default true null false com migration reversivel; grupos existentes ficam selecionados; sync insere novos desmarcados e nunca sobrescreve `selected` (D-10) | VERIFIED (migration em producao e item humano) | `20261212150000_add_selected_to_whatsapp_groups.rb`; schema.rb:272; `GroupSynchronizer` usa `upsert_all(..., update_only: %i[subject announce active synced_at])` com `selected: false` so no INSERT (group_synchronizer.rb:48-53). 67 linhas novas de teste do synchronizer (novo desmarcado, existente preservado, reativado preservado) passam. |
| 8 | Endpoints IA de grupos escopados pela instancia do cliente: `POST /clients/:id/whatsapp_groups/sync` (202/409/422/503), `GET` com `selected=true|false|all`, flag `selected` e `meta.sync`, `PATCH .../:group_id` e `PATCH .../whatsapp_groups` em lote tudo ou nada com 400 para lista malformada (D-11, WR-02, WR-03) | VERIFIED | clients_controller.rb (`sync_whatsapp_groups`, `whatsapp_groups`, `update_whatsapp_group`, `select_whatsapp_groups`, `raw_id_list`); `Whatsapp::GroupSyncRequest` compartilhado com o admin (guard de 15 s e de irmas); `Whatsapp::GroupSelection` com `FOR UPDATE` em ordem de id, conferencia de linhas gravadas e rollback. 49 testes de clients_controller + `group_selection_test.rb` + teste de isolamento em `cross_client_isolation_test.rb` passam (grupo de outro cliente/inativo/inexistente/nao numerico = 404, nada muda). |
| 9 | Paridade e restricao no admin: pagina de grupos com escolha por checkbox, gravando so o que mudou; divulgacoes (admin, API e backstop no model) so aceitam grupos ativos E escolhidos (D-12, WR-04) | VERIFIED (visual e item humano) | `Admin::WhatsappGroupsController#update_selection` + `_selection_form.html.erb` (`originally_selected_ids[]`, recusa sem a chave); rota `patch :update_selection`; `WhatsappGroup.available_for_divulgacao` usado em `Admin::DivulgacoesController`, `Api::V1::Ai::DivulgacoesController` e `_picker`; `Divulgacao#grupos_ativos_e_escolhidos` (on: :create). Testes de admin (225 + 68 linhas novas) e de model passam. |
| 10 | Transversais: Rack::Attack 60/min e envelope/erros padrao mantidos; `docs/api-ia.md` atualizado e teste de sincronia rotas e docs com piso 17; testes por endpoint, isolamento e estados invalidos (D-13, D-14, D-15) | VERIFIED | `config/initializers` sem diff; 17+ rotas `/api/v1/ai/*` (excl. docs) todas citadas no doc (teste "a documentacao cita todas as rotas" e "descreve os contratos da fase 34" passam); gate de escopo: 24 arquivos alterados em app/config/db/lib, todos na lista permitida; nada em Gemfile, initializers, jobs, admin/artes, APIs admin/cliente ou ArteSerializer. |
| 11 | As corridas (PATCH x criacao de divulgacao, lote de grupos x sync, form do admin x IA) sao serializadas pelos locks (WR-01, WR-03, WR-04) | PRESENT_BEHAVIOR_UNVERIFIED | Codigo presente e ligado: `arte.lock!` dentro de `Arte.transaction` nos dois `create` de divulgacao e `with_lock` no PATCH; `FOR UPDATE ... ORDER BY id` em `GroupSelection`; diff de estado no form do admin. Os testes provam a ordem das consultas e simulam a corrida de forma deterministica (subscriber de `sql.active_record`), mas nenhum exercita duas conexoes reais. Roteado para verificacao humana. |

**Score:** 10/11 truths verified (1 present, behavior-unverified)

### Required Artifacts

| Artifact | Expected | Status | Details |
|----------|----------|--------|---------|
| `app/controllers/api/v1/ai/artes_controller.rb` | show, update (multipart), mark_revised, filtro status | VERIFIED | Substantivo (372 linhas), rotas ligadas, testes cobrem cada ramo |
| `app/controllers/api/v1/ai/approval_responses_controller.rb` + serializer | index/create com source ai | VERIFIED | Ligado em routes.rb:80; serializer expoe `source` e `arte_status` |
| `app/controllers/api/v1/ai/clients_controller.rb` | sync, list com selected, PATCH unitario e lote | VERIFIED | 4 rotas em routes.rb:87-90 |
| `app/services/whatsapp/group_selection.rb`, `group_sync_request.rb` | selecao tudo ou nada; guard de sync compartilhado | VERIFIED | Usados pela API e pelo admin (sem duplicacao) |
| `app/services/whatsapp/group_synchronizer.rb` | sync preserva `selected` | VERIFIED | `update_only` no upsert |
| `app/models/{arte,approval_response,whatsapp_group,divulgacao}.rb` | regras D-02/D-03/D-08/D-10/D-12 | VERIFIED | Cada regra tem teste de model |
| `db/migrate/20261212140000_*`, `20261212150000_*`, `db/schema.rb` | colunas `source` e `selected` | VERIFIED | Reversiveis; schema na versao 2026_12_12_150000 |
| `app/controllers/admin/whatsapp_groups_controller.rb`, `_selection_form`, `_picker`, `index`, `show` | UI de escolha | VERIFIED (visual pendente) | Rota `update_selection` ligada |
| `docs/api-ia.md` | contratos da fase 34 | VERIFIED | 452 linhas; servido por `GET /ai/docs`; teste de sincronia passa |
| Testes (14 arquivos, 2051 linhas novas) | por endpoint, isolamento, estados invalidos | VERIFIED | Ver execucao abaixo |

### Key Link Verification

| From | To | Via | Status | Details |
|------|----|-----|--------|---------|
| `artes#update` | `Arte#return_to_pending_if_content_changed` / `locked_by_divulgacao?` | chamadas dentro do `with_lock` | WIRED | artes_controller.rb:168,188,191 |
| `approval_responses#create` | `ApprovalResponse` (validacao + broadcasts) | `build(... source: :ai).save!` | WIRED | Mesmos callbacks do portal do cliente |
| `clients#sync_whatsapp_groups` e `admin#sync` | `Whatsapp::GroupSyncRequest` | chamada unica | WIRED | Mesmo guard nas duas portas |
| `clients#update_whatsapp_group/select_whatsapp_groups` e `admin#update_selection` | `Whatsapp::GroupSelection` | chamada unica | WIRED | Escopo sempre `instance.whatsapp_groups.active_groups` |
| `divulgacoes#create` (API e admin) | `WhatsappGroup.available_for_divulgacao` + `arte.lock!` | `scoped_eligible_groups` / `Arte.transaction` | WIRED | Backstop em `Divulgacao#grupos_ativos_e_escolhidos` |
| `GroupSynchronizer` | `selected` preservado | `upsert_all(update_only:)` | WIRED | Novo grupo entra com `selected: false` |
| `config/routes.rb` | `docs/api-ia.md` | teste de sincronia rotas e docs | WIRED | Piso 17 rotas |

### Data-Flow Trace (Level 4)

| Artifact | Data Variable | Source | Produces Real Data | Status |
|----------|---------------|--------|--------------------|--------|
| `GET /clients/:id/whatsapp_groups` | `@groups` | `client.whatsapp_instance.whatsapp_groups.where(active: true)` + filtro `selected` + pagy | Sim (consulta ao cache local; `meta.sync` vem das colunas da instancia) | FLOWING |
| `GET/PATCH /artes/:id` | `arte` | `Arte.find` / `with_lock` + `save!` | Sim | FLOWING |
| `GET /artes/:arte_id/approval_responses` | `@arte.approval_responses` | Associacao ordenada por `created_at desc` | Sim | FLOWING |
| `_selection_form` | `groups` / `originally_selected_ids` | `@active_groups` paginado, `g.selected?` | Sim | FLOWING |

### Behavioral Spot-Checks

| Behavior | Command | Result | Status |
|----------|---------|--------|--------|
| Testes da fase (14 arquivos, banco `calendario_livia_test_bot`) | `bash tmp/ai_upload_test.sh <14 arquivos>` | 362 runs, 1904 assertions, 0 failures, 0 errors, 0 skips | PASS |
| Regressao ampla (todos os `*_test.rb`, sem `test/system`) | `bash tmp/ai_upload_test.sh <todos>` (uma execucao) | 759 runs, 3245 assertions, 0 failures, 0 errors, 0 skips (igual ao declarado no REVIEW-FIX; acima do piso 710 do plano) | PASS |
| Lint | `bundle exec rubocop` | 179 files inspected, no offenses detected | PASS |
| Seguranca estatica | `bundle exec brakeman -q --no-pager` | Security Warnings: 0 (1 ignorado preexistente), Rails 8.1.4.1 | PASS |
| Escopo do diff | `git diff --quiet b367cb4 -- Gemfile* config/initializers app/jobs admin/artes api/v1/admin api/v1/client arte_serializer` | sem diff; 24 arquivos em app/config/db/lib, todos na lista permitida | PASS |
| Helpers locais fora do git | `git ls-files tmp/ai_upload_*` | 0 arquivos | PASS |

Testes de sistema (`test/system`, navegador) nao rodam localmente e nao foram executados; valem no CI.

### Probe Execution

Nenhum probe declarado nos planos da fase (`scripts/*/tests/probe-*.sh` inexistentes). Step 7c nao se aplica.

### Requirements Coverage

O ROADMAP declara `Requirements: TBD` para a fase 34 e os PLANs listam IDs internos da propria fase; `REQUIREMENTS.md` nao mapeia requisitos formais para a fase 34. Nao ha requisito orfao. A cobertura foi avaliada contra as decisoes D-01..D-15 (truths 1-10).

### Anti-Patterns Found

| File | Line | Pattern | Severity | Impact |
|------|------|---------|----------|--------|
| (arquivos alterados na fase) | - | `TBD`/`FIXME`/`XXX` | - | Nenhuma ocorrencia nos 25 arquivos de app/config/db/docs alterados |
| `app/views/admin/whatsapp_groups/_group_row.html.erb` | 4 | checkboxes com o mesmo `id` HTML (IN-05 do review) | Info | HTML invalido/acessibilidade; clique funciona (o label envolve o input). Nao corrigido |
| `app/services/whatsapp/group_synchronizer.rb`, `admin/whatsapp_instances_controller.rb` | 48-53 / 116 | grupo reativado ou re-pareado volta com a escolha antiga (IN-02) | Info | Coerente com "grupos existentes ficam selecionados" (D-10); decisao de produto se quiser limpar a escolha no `unlink` |
| `app/models/approval_response.rb`, views admin de aprovacao | - | admin mostra resposta da IA como se fosse do cliente; edicao que volta a pending nao faz broadcast (IN-03) | Info | D-08 pede so registrar a origem (feito na API e no banco); UX do admin fica para depois |
| `app/models/arte.rb` | 50-52 | platform/scheduled_on/approval_deadline nao devolvem a arte para aprovacao (IN-01) | Info | Decisao documentada em docs/api-ia.md; D-02 fala em legenda e midia |
| `app/controllers/api/v1/ai/artes_controller.rb` | 148-196 | `update` concentra transacao, storage e rollback (IN-04) | Info | Divida tecnica; comportamento coberto por testes |

Os achados IN-01..IN-05 do 34-REVIEW.md ficaram fora do escopo do code-fix pedido (so WR-01..WR-05); nenhum e bloqueante. Os cinco WR foram corrigidos e verificados no codigo (WR-01 `lock!` nos dois creates; WR-02 `raw_id_list`; WR-03 `FOR UPDATE` + conferencia de linhas + 404 em vez de 500; WR-04 `originally_selected_ids`; WR-05 upload antes do lock).

### Human Verification Required

Itens detalhados no frontmatter (`human_verification`), colhidos dos `<human-check>` do plano 34-04 e da analise propria:

1. **Painel admin de grupos** - validar visualmente a escolha de grupos e o estado vazio do formulario de divulgacao (inclui mobile e id HTML repetido).
2. **Sync real com cliente de teste** - 202, 409, `meta.sync`, novos desmarcados e existentes preservados contra a Evolution real.
3. **Troca de arquivo no storage real** - PATCH multipart, purga do objeto antigo no MinIO/S3, 503 sem objeto orfao.
4. **Migration em producao** - `selected` true em todos os grupos existentes e `source` client em todas as respostas antigas.
5. **Corridas concorrentes reais** - PATCH x POST /divulgacoes, lote x sync, form do admin x IA (tambem a janela residual: grupos nao sao travados no create da divulgacao).

### Gaps Summary

Nenhum gap. Todas as decisoes D-01..D-15 e os criterios do ROADMAP estao implementados, ligados e cobertos por testes que reproduzem verdes (362 runs na fase, 759 na regressao ampla), com rubocop e brakeman limpos e escopo do diff restrito ao permitido. O status e `human_needed` porque a unica verdade que nao tem prova comportamental (corrida entre conexoes reais) e os itens de UI, Evolution, storage e producao dependem de um humano ou do ambiente real. As conclusoes do SUMMARY foram conferidas contra o codigo, nao aceitas por declaracao.

---

_Verified: 2026-12-12_
_Verifier: Claude (gsd-verifier)_
