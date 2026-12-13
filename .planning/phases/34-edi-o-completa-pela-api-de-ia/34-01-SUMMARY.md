---
phase: 34-edi-o-completa-pela-api-de-ia
plan: 01
subsystem: api-ia
tags: [rails, active-storage, api, aprovacao, artes]
status: complete
requires:
  - phase: 33-upload-ia
    provides: guard media_file_param_invalid?, STORAGE_FAILURE_CLASSES, upload multipart na API de IA
  - phase: 32-divulga-es-na-api-de-ia
    provides: Divulgacao e cancelar! (libera a edicao pelo D-03)
provides:
  - "GET /api/v1/ai/artes/:id e PATCH/PUT /api/v1/ai/artes/:id (edicao completa da arte)"
  - "Arte#return_to_pending_if_content_changed e Arte#locked_by_divulgacao? (D-02, D-03)"
  - "GET/POST /api/v1/ai/artes/:arte_id/approval_responses com source ai"
  - "POST /api/v1/ai/artes/:id/mark_revised e filtro status em GET /artes"
  - "approval_responses.source (client|ai)"
affects: [34-02, 34-03, 34-04]
tech-stack:
  added: []
  patterns:
    - "upload ao storage antes do save, dentro de with_lock (falha vira 503 sem alteracao)"
    - "excecoes internas do controller + rescue_from em vez de return dentro de with_lock"
key-files:
  created:
    - app/controllers/api/v1/ai/approval_responses_controller.rb
    - app/serializers/api/v1/ai/approval_response_serializer.rb
    - db/migrate/20261212140000_add_source_to_approval_responses.rb
    - test/controllers/api/v1/ai/approval_responses_controller_test.rb
  modified:
    - app/models/arte.rb
    - app/models/approval_response.rb
    - app/controllers/api/v1/ai/artes_controller.rb
    - config/routes.rb
    - db/schema.rb
    - docs/api-ia.md
    - test/controllers/api/v1/ai/artes_controller_test.rb
    - test/models/arte_test.rb
    - test/models/approval_response_test.rb
key-decisions:
  - "Regra D-02 fica no model Arte e e chamada so pelo PATCH da IA; a UI admin nao a adota (evita regressao do fluxo change_requested -> mark_revised da fase 19)."
  - "check_editable equivalente (D-04) = D-03 + D-02, porque bloquear approved impediria reaprovar (D-06)."
  - "PATCH aceita os campos do POST menos client_id; status nunca."
  - "GET /artes ganha status opcional (default approved) para a IA achar artes pending."
  - "approval_responses.source integer default 0 (client), ai = 1 (D-08)."
duration: ~35min
completed: 2026-12-12
plan_head_before: 3b258bcdc768db61b00e5593f914efa77f9b4321
plan_head_after: b7a9ba5e1409c1321278790fc9cbebe7689c27b4
commits: 3
actuals:
  tokens: 36000
  tasks: 3
  commits: 3
---

# Phase 34 Plan 01: Edicao e aprovacao de artes pela API de IA Summary

PATCH/PUT e GET de `/api/v1/ai/artes/:id` com volta para `pending` quando o conteudo muda, troca de midia com upload antes do save, bloqueio por divulgacao ativa, e aprovacao/reaprovacao/mark_revised pela IA com origem registrada em `approval_responses.source`.

## Tarefas

| Task | Nome | Commit | Arquivos principais |
|------|------|--------|---------------------|
| 1 | Tracer: PATCH caption volta para pending + GET :id | 6b2fd34 | routes.rb, arte.rb, ai/artes_controller.rb, docs/api-ia.md |
| 2 | Troca de midia (upload antes do save, purge, 503) e bloqueio D-03 | 323388e | arte.rb, ai/artes_controller.rb, testes |
| 3 | approval_responses, mark_revised, filtro status, migracao source | b7a9ba5 | migracao, approval_responses_controller, serializer, docs |

## O que foi entregue

- **Regra D-02 no model:** `Arte::APPROVAL_CONTENT_ATTRIBUTES` (caption, external_url, media_type) + `attachment_changes["media_file"]`; `return_to_pending_if_content_changed` so atribui o status. O historico de `approval_responses` nunca e apagado.
- **PATCH/PUT:** envelope e serializer do POST mais `meta.returned_to_pending`; 400 para corpo vazio, `platform`/`media_type` fora do enum e `media_file` que nao e upload; `status` e `client_id` ignorados.
- **Troca de midia:** blob montado com `build_after_unfurling`, `validate!` antes de qualquer byte ao storage, `upload_without_unfurling` antes do `save!`, tudo dentro de `with_lock`. Falha de storage vira 503 `storage_unavailable` sem alteracao; se o save falhar depois do upload, o arquivo e apagado em melhor esforco (so quando o blob nao chegou a ser gravado). O blob antigo e purgado pelo Active Storage depois do commit (PurgeJob), sem chamada manual.
- **D-03:** `locked_by_divulgacao?` (qualquer divulgacao nao cancelada) dentro do lock -> 422 `validation_error` field `base`; cancelar libera.
- **Aprovacao pela IA:** `POST/GET /artes/:arte_id/approval_responses` pelo model (mesma validacao e broadcasts), `source: :ai` fixo (ignora `source` do corpo), lock da arte; `POST /artes/:id/mark_revised`; `GET /artes?status=`.
- **Migracao reversivel** `approval_responses.source` (`db:migrate:redo` deixa o `schema.rb` identico; diff do schema = so `version` + coluna).
- **Docs:** `docs/api-ia.md` reescrita nas regras 1.5, fluxo (secao 4), tabela de erros e secao 5.2 (todas as rotas novas citadas; teste de sincronia verde).

## Verificacao

- Receita local (`tmp/ai_upload_test.sh`, banco `calendario_livia_test_bot`): suites do plano 136 runs, 0 falhas; regressao ampla (api/ai, api/client, admin controllers, models, jobs) 488 runs, 0 failures, 0 errors, 0 skips.
- `bin/rubocop` limpo nos arquivos alterados; `ruby -c` ok; `bundle exec brakeman --no-pager -q`: 0 warnings (1 ignorada, a de baseline).
- Rotas de IA sem docs: 8 -> 14. `Admin::ArtesController`, `app/views/admin/artes`, `rack_attack.rb`, `Gemfile` e `Gemfile.lock` intactos em relacao a b367cb4.
- `bin/rails test` no banco padrao nao foi usado (banco de teste de outro usuario do SO); o CI continua sendo a autoridade.

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 1 - Bug prevention] Cleanup do arquivo orfao so quando o blob nao foi gravado**
- **Found during:** Task 2
- **Issue:** apagar o arquivo enviado em qualquer erro depois do upload destruiria o arquivo de uma arte ja commitada se a falha viesse de um callback pos-commit.
- **Fix:** `discard_uploaded_blob` so chama `blob.delete` quando `ActiveStorage::Blob.exists?(id:)` e falso; o rescue fica fora do `with_lock`.
- **Files modified:** app/controllers/api/v1/ai/artes_controller.rb
- **Commit:** 323388e

**2. [Rule 1 - Bug prevention] Filtro de status invalido via excecao propria**
- **Found during:** Task 3
- **Issue:** o plano pedia 400 sem indicar o mecanismo; `ActionController::BadRequest` nao e tratado pelo `Api::V1::BaseController` (viraria resposta nao-envelope).
- **Fix:** `InvalidFilter` + `rescue_from` no controller (mesmo padrao do `Divulgacoes`), aceitando so String que seja chave do enum (Array/Hash -> 400).
- **Commit:** b7a9ba5

**3. [Rule 2 - Missing critical] Comentario do POST aceito so como escalar**
- **Issue:** `params[:comment]` como Hash/Array poderia estourar na atribuicao ao `text`.
- **Fix:** `params.permit(:comment)[:comment]` no create de approval_responses.
- **Commit:** b7a9ba5

**4. [Escopo da migracao] Migracao de rebranding aplicada junto no banco de dev**
- `bin/rails db:migrate` em development aplicou tambem `20261212120000` (esperado e previsto no plano); o `schema.rb` mudou so em `version` + coluna `source`.

Fora isso, o plano foi executado como escrito.

## Issues Encontrados / Falhas

Nenhuma falha. Observacao de ambiente: `ActiveSupport::TestCase` nao tem `fixture_file_upload`; nos testes de model foi usado `file_fixture(...).open` em vez dele.

## Known Stubs

Nenhum.

## Threat Flags

Nenhum novo alem do threat_model do plano (T-34-01..T-34-07, T-34-10 mitigados e cobertos por teste; T-34-08 e T-34-09 aceitos conforme registrado).

## Self-Check: PASSED

- Arquivos criados e commits 6b2fd34, 323388e, b7a9ba5 conferidos como ancestrais de HEAD; `commits: 3` medido por `git rev-list --count` a partir de `plan_head_before`.
