# Phase 34: Edição completa pela API de IA - Research

**Researched:** 2026-12-12 (pesquisa de código feita pelo planner, sem agente separado)
**Domain:** Rails 8.1.4.1 — API de IA (`/api/v1/ai/*`), Active Storage 8.1, cache de grupos do WhatsApp
**Confidence:** HIGH (tudo lido no código e nas gems vendorizadas; nada depende de doc externa)

## Summary

A fase é uma nova porta para regras que já existem. Os pontos que exigem cuidado são três: (1) trocar a mídia por PATCH
sem deixar a arte apontando para um blob sem arquivo quando o storage falha, (2) modelar a "escolha" de grupos sem
quebrar o `active` (que significa "ainda existe na Evolution") nem as ~40 criações de grupo nos testes, e (3) manter o
teste de sincronia rotas↔docs verde em cada plano.

**Recomendação principal:** regra "edição volta para pending" no model `Arte`, chamada só pelo PATCH da IA; upload
antes do save no PATCH; coluna `whatsapp_groups.selected` com default `true` no banco e o sync inserindo grupos novos
com `selected: false` explícito + `update_only` no `upsert_all`.

## Achados de código (com referência)

1. **`Api::V1::Ai::ArtesController`** (149 linhas): só `index`/`create`. Reaproveitáveis no PATCH:
   `media_file_param_invalid?` (guard 400, T-33-01), `STORAGE_FAILURE_CLASSES` + `storage_failure?` (lista do 503) e
   `render_media_file_invalid`. `index` lista só `approved`, sem filtro de status.
2. **`Admin::ArtesController#update`** (linhas 38-51): chama `purge_later` ANTES do `save` (se o save falhar, o arquivo
   já foi removido). Não copiar. `check_editable` (93-97) bloqueia `approved`: aplicado ao pé da letra impediria D-02 e
   D-06 (reaprovar). `mark_revised` (61-68): `change_requested -> revised!`.
3. **Active Storage 8.1.4.1** (vendor/bundle): `has_one_attached` usa `has_one ..., dependent: :destroy` e o anexo tem
   `after_destroy_commit :purge_dependent_blob` com default `:purge_later`. Ou seja, substituir o arquivo ou atribuir
   `nil` já purga o blob antigo depois do commit (D-04 sai de graça). O upload dos bytes acontece em
   `after_commit(... ) { attachment_changes.delete(name).try(:upload) }`: no PATCH, uma falha de storage deixaria a arte
   com um blob novo sem arquivo e o antigo já a caminho do purge. Solução: **upload antes do save**:
   `ActiveStorage::Blob.build_after_unfurling(io: upload.open, filename:, content_type:, record:)` (identifica o tipo
   pelos bytes, calcula checksum, não grava), atribuir o blob, `validate!`, `blob.upload_without_unfurling(upload.open)`,
   `save!`. `Blob#key` é gerado sob demanda (linha 191) e `service_name` vem de `after_initialize` (linha 48), então o
   upload de blob não salvo funciona. Para um `ActiveStorage::Blob` o `CreateOne#upload` é no-op (sem upload duplo).
4. **active_storage_validations 3.0.5**: `content_type` e `size` leem `blob.content_type`/`blob.byte_size`; só a
   proteção de spoofing baixa bytes e ela está desligada no model. Validar antes do upload funciona sem download.
5. **`ApprovalResponse`**: `arte_must_be_pending` (pending|revised), `sync_arte_status` e `broadcasts_to_admin`
   (after_create_commit). Sem coluna de origem. `Api::V1::Client::ApprovalResponsesController` é o padrão a espelhar
   (guard de enum -> 400, `Arte.transaction` + `lock.find`).
6. **`Divulgacao`/`Divulgacoes::DispatchJob`**: o job não confere `scheduled_for` (dispara no horário enfileirado).
   PATCH de horário não é seguro sem mexer no motor -> D-09 fecha como "reagendar = cancelar + criar" (só docs).
   `Whatsapp::SendToGroupJob` reconfere `arte.approved?` no envio (`arte_nao_aprovada`): a corrida edição x agendamento
   fica coberta no momento do envio.
7. **`WhatsappGroup`** + **`Whatsapp::GroupSynchronizer`**: `active` = existe na Evolution; `upsert_all(rows,
   unique_by: %i[whatsapp_instance_id remote_jid])` sem `update_only` (o UPDATE hoje cobre exatamente subject, announce,
   active, synced_at). Pontos que hoje definem "grupo elegível" (todos `where(active: true)`):
   `Admin::DivulgacoesController#scoped_active_groups`, `Api::V1::Ai::DivulgacoesController#scoped_active_groups`,
   `_picker.html.erb` (default), `divulgacoes/new.html.erb` (`submit_disabled`), `Api::V1::Ai::ClientsController#whatsapp_groups`.
8. **Sync admin** (`Admin::WhatsappGroupsController#sync`): `connected?`, `siblings.groups_sync_syncing.exists?`,
   `Rails.cache.write("wa_groups_sync_#{instance_name}", true, unless_exist: true, expires_in: 15.seconds)`,
   `update!(syncing)`, `perform_later`. Se o `perform_later` falhar, o estado fica `syncing` e o guard de irmãs bloqueia
   todo sync futuro: o serviço compartilhado reverte para `idle`. `groups_sync_error` só guarda códigos curtos
   (`not_connected`, `transient`, `permanent`, `config_error`, `unexpected_error`).
9. **Testes sensíveis a formato:** `test/controllers/api/v1/ai/clients_controller_test.rb:176` compara as chaves exatas
   do grupo (`%w[display_name id remote_jid]`, vai ganhar `selected`); `test/controllers/admin/whatsapp_groups_controller_test.rb:49/53`
   conta `type="checkbox"` (25/5) na index, então a UI de escolha não pode acrescentar checkbox de "selecionar todos";
   "Seleção inválida" é `assert_match` de prefixo (o resto da frase pode mudar).
10. **Teste de sincronia** (`test/controllers/api/v1/ai/docs_controller_test.rb`): exige `"VERBO /rota"` literal com os
    params da rota (`:id`, `:arte_id`, `:group_id`). `resources ... :update` gera PATCH **e** PUT: a doc precisa citar
    `PUT /artes/:id`. Rotas de IA (sem docs): HEAD 8 -> 14 (34-01) -> 16 (34-02) -> 17 (34-03).
11. **Rack::Attack:** `api/ai_by_key` e `api/ai_by_ip` filtram por prefixo `/api/v1/ai/`: endpoints novos herdam os
    60/min (D-13), nada a mudar.
12. **Pré-existente, fora de escopo:** `POST /artes` com `platform`/`media_type` fora do enum levanta `ArgumentError`
    (500). O PATCH ganha guard 400; o `create` não é tocado (follow-up para o humano).

## Ambiente de verificação

- `bin/rails test` não roda (banco de teste padrão é de outro usuário do SO).
- A receita local da fase 33 funciona e é complementar ao CI: `bash tmp/ai_upload_test.sh <arquivos>` (banco pessoal
  `calendario_livia_test_bot`). Baseline em HEAD b367cb4: 283 runs, 0 failures nas suítes afetadas (IA artes/divulgações,
  admin grupos/divulgações/artes, cross-client, synchronizer, models arte/approval_response/whatsapp_group/divulgacao,
  jobs dispatch/send); docs + clients de IA: 19 runs.
- Banco de dev: `db:schema:dump` idêntico ao `db/schema.rb` exceto a migração pendente `20261212120000` (rebranding).
  `bin/rails db:migrate` em dev aplica as duas; o diff do `schema.rb` deve mostrar só `version` + a coluna nova.
- Dev usa storage `amazon` (MinIO): verificações por `bin/rails runner` usam artes com `external_url`, sem anexo,
  dentro de transação com `raise ActiveRecord::Rollback`.
- `bin/brakeman` falha com exit 5 por causa de `--ensure-latest` (8.1.1 disponível). Usar
  `bundle exec brakeman --no-pager -q` (baseline: 0 warnings, 1 ignorada).
- `bin/rubocop` limpo nos arquivos afetados em HEAD.

## Escolhas de discrição (Claude's Discretion)

| Tema | Escolha | Motivo |
|---|---|---|
| Onde fica D-02 | `Arte#content_changed_for_approval?` + `Arte#return_to_pending_if_content_changed`, chamados pelo PATCH da IA | Regra única no model. A UI admin NÃO adota: editar `change_requested` viraria `pending`, sumiria o `mark_revised` e o broadcast de revisada da fase 19 (regressão); o admin nem edita `approved` |
| "check_editable equivalente" (D-04) | Guard da IA = D-03 (`Arte#locked_by_divulgacao?`: divulgação não cancelada) + D-02 | Bloquear `approved` tornaria D-06 (reaprovar) impossível |
| Campos do PATCH | Os do POST menos `client_id`; `status` nunca | "Tudo o que o admin faz"; trocar imagem por vídeo exige `media_type` |
| Gatilho do reset | `caption`, `external_url`, `media_type` ou arquivo mudaram | D-02 fala em legenda ou mídia |
| PATCH vazio | 400 | Pega erro de chave da IA em vez de 200 silencioso |
| Resposta do PATCH | Mesmo serializer + `meta.returned_to_pending` | A IA sabe que precisa pedir nova aprovação |
| Descobrir artes pendentes | `GET /artes` ganha `status` opcional (default `approved`) | Sem isso a IA não acha artes `pending` para aprovar (D-05) |
| Origem da resposta (D-08) | `approval_responses.source` integer default 0 (`client`), `ai` = 1 | Uma coluna, reversível, histórico fica `client` |
| Coluna de escolha (D-10) | `whatsapp_groups.selected` boolean, default `true`, null false; sync insere novos com `selected: false` e usa `update_only` | Existentes ficam escolhidos; grupos criados fora do sync (testes) não mudam; o sync nunca sobrescreve a escolha |
| Lote de seleção (D-11) | `PATCH /clients/:id/whatsapp_groups` com `selected_ids`/`unselected_ids`, tudo-ou-nada, teto 500 ids; unitário `PATCH .../:group_id` com `selected` | Uma chamada define a seleção inteira; o form admin usa o mesmo serviço |
| Default do filtro | `selected=true` | Os ids devolvidos continuam válidos para `whatsapp_group_ids` |
| Sync pela IA | 202 / 409 `sync_in_progress` / 422 sem conexão / 503 `enqueue_failed`; `meta.sync` no GET | Envelope padrão (D-13); polling sem endpoint novo |
| Backstop de D-12 | `Divulgacao` valida grupo ativo e escolhido `on: :create` | Mesmo padrão do SEG-02 |
| UI admin (D-12) | Checkbox por linha + "Salvar seleção" na página de grupos, com as classes Tailwind existentes | Sem componente novo; sem UI-SPEC |

## Pitfalls para os executores

- `return` dentro de `with_lock`/`transaction` faz commit no Rails 7.1+: use exceções e trate fora.
- `with_lock` recarrega a linha: atribua os campos DEPOIS do lock.
- `upsert_all([])` levanta ArgumentError (já guardado por `if rows.any?`); todas as linhas do lote precisam ter as mesmas chaves.
- `raise_on_missing_callback_actions = true`: `before_action only:` só com ações que existem.
- Migrações com nome explícito e timestamp maior que `20261212120000` (`20261212140000`, `20261212150000`).
- Nunca ler `.env` nem `config/master.key`.
