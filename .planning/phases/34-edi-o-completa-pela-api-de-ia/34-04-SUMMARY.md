---
phase: 34-edi-o-completa-pela-api-de-ia
plan: 04
subsystem: api-ia
tags: [rails, docs, api, isolamento, gate-final]
status: complete
requires:
  - phase: 34-01
    provides: PATCH/GET artes, mark_revised e meta.returned_to_pending
  - phase: 34-02
    provides: approval_responses (source ai) e selecao de grupos (selected, selected_ids/unselected_ids)
  - phase: 34-03
    provides: POST whatsapp_groups/sync, meta.sync e 409 sync_in_progress
provides:
  - "docs/api-ia.md final: regras 5-9, tabela de status completa, quatro fluxos (divulgar, editar e reaprovar, escolher grupos, Reagendar) e limites"
  - "Teste de sincronia rotas x docs com piso 17 e teste dos termos de contrato da fase 34"
  - "4 testes de isolamento cross-client da selecao de grupos pela API (cliente B e cliente-irmao)"
  - "Gate final da fase 34 (sintaxe, rubocop, brakeman, suite local, escopo do diff, migracoes)"
affects: []
tech-stack:
  added: []
  patterns:
    - "teste de isolamento com controle positivo antes da tentativa forasteira, sensivel a mutacao do escopo"
key-files:
  created: []
  modified:
    - docs/api-ia.md
    - test/controllers/api/v1/ai/docs_controller_test.rb
    - test/integration/cross_client_isolation_test.rb
key-decisions:
  - "Reagendar documentado como cancelar + criar; nao existe PATCH de horario porque o DispatchJob ja esta enfileirado para o horario original (D-09)."
  - "No fluxo de reaprovacao, a doc explica os dois caminhos de change_requested: editar conteudo ja volta para pending; editar so titulo/datas/plataforma exige mark_revised."
duration: ~35min
completed: 2026-12-12
plan_head_before: 8697aafa407121f4c190c56adfe56647a87c81b1
plan_head_after: 17165ae9f56f17f83807fad9fcf268e8991736de
commits: 2
actuals:
  tokens: 4000
  tasks: 3
  commits: 2
---

# Phase 34 Plan 04: Documentacao final, isolamento da selecao de grupos e gate da fase Summary

A API de IA agora tem documentacao coerente com os quatro planos da fase 34 (editar, reaprovar, escolher grupos, sincronizar e reagendar), o isolamento por cliente da selecao de grupos esta provado com testes sensiveis a mutacao e o gate final passou com 739 runs verdes.

## Tarefas

| Task | Nome | Commit | Arquivos principais |
|------|------|--------|---------------------|
| 1 | Tracer: documentacao final servida por GET /api/v1/ai/docs, com Reagendar e piso 17 | e060488 | docs/api-ia.md, docs_controller_test.rb |
| 2 | Isolamento cross-client da selecao de grupos com controle positivo | 17165ae | cross_client_isolation_test.rb |
| 3 | Gate final (verificacao, sem arquivo rastreado alterado) | - | nenhum |

## O que foi entregue

- **Doc**: regras 5-9 (arte editavel sem exclusao; edicao volta para `pending` com `meta.returned_to_pending`; arte em divulgacao nao e editavel; aprovar em nome do cliente so com confirmacao do humano e `"source": "ai"`; escolher grupos exige confirmacao). Tabela de status com 400, 401, 404, `page_out_of_range`, 409 `sync_in_progress`, 422 (edicao bloqueada `base`, `mark_revised` `status`, aprovacao `arte`, sync sem WhatsApp `base`), 429, 503 `enqueue_failed` (divulgacao e sync) e 503 `storage_unavailable` (POST "nada foi criado", PATCH "nada foi alterado"). Secao 4 virou "Fluxos recomendados" com quatro fluxos numerados citando os endpoints exatos, incluindo "Reagendar" (cancelar e criar, sem recriar quando o cancel responde `em_andamento`/`concluida`). Secao 6 ganhou o lote de ate 500 ids e o PATCH de arquivo com os mesmos tipos e menos de 50 MB.
- **docs_controller_test**: piso do teste de sincronia de 8 para 17 e teste novo dos oito termos de contrato (3 -> 4 runs).
- **cross_client_isolation_test**: 4 testes novos (8 -> 12 runs): PATCH de grupo do B pela URL do A; lote misto 404 tudo-ou-nada; cliente-irmao com mesmo `instance_name` e mesmo `remote_jid`; `selected=all` sem grupos de B nem da irma. Todos com controle positivo antes da tentativa forasteira.
- **Mutation check**: trocar temporariamente o escopo de `Whatsapp::GroupSelection` para `WhatsappGroup.active_groups` (cru) fez 3 testes falharem (12 runs, 3 failures); arquivo restaurado, sem diff em `app/`.

## Conferencia da doc contra os controllers

Cada afirmacao nova foi conferida contra os cabecalhos de contrato de `artes_controller`, `approval_responses_controller`, `clients_controller` e `divulgacoes_controller` (status, `field`, mensagens, limite de 500 ids, `meta.sync` com tres chaves, `selected=true` padrao). Um ajuste foi necessario ao escrever o fluxo de reaprovacao: `Arte#return_to_pending_if_content_changed` tambem age a partir de `change_requested` (so nao age em `pending`), entao o texto diferencia edicao de conteudo (volta para `pending`) de edicao so de titulo/datas (segue `change_requested`, precisa de `mark_revised`). `DispatchJob` nao confere `scheduled_for` na execucao, motivo de nao haver PATCH de horario.

## Gate final (Task 3)

| Gate | Resultado |
|------|-----------|
| `ruby -c` em todos os `.rb` alterados desde b367cb4 | OK |
| `bin/rubocop` nos 31 arquivos alterados desde b367cb4 (exceto schema.rb) | 0 offenses |
| `bundle exec brakeman --no-pager -q` | Security Warnings: 0 (1 ignorada, a de baseline) |
| Suite local completa sem test/system (`tmp/ai_upload_test.sh`, banco `calendario_livia_test_bot`) | 739 runs, 3135 assertions, 0 failures, 0 errors, 0 skips (piso 710; HEAD b367cb4: 630) |
| `git diff --quiet b367cb4` em Gemfile, Gemfile.lock, config/initializers, app/jobs, UI admin de artes, APIs admin e client, arte_serializer | intacto |
| Diff de app/config/db/lib contra a lista permitida | "fora da lista: nenhum" |
| Rotas de IA (exceto /docs) | 17 |
| Migracoes 20261212120000, 20261212140000, 20261212150000 em development | up |
| `tmp/ai_upload_*` fora do indice do git | OK |

Observacoes: (1) as suites rodaram pela receita local no banco pessoal; o CI continua sendo a autoridade (D-15). (2) `bin/brakeman` do CI usa `--ensure-latest` e falha so porque ha brakeman 8.1.1 publicado (pre-existente, fora de escopo; nenhuma gem alterada); usei `bundle exec brakeman`. (3) Nenhum desvio de plano anterior tocou arquivo fora da lista permitida.

### Riscos aceitos (fase 34)

- Upload de ate 50 MB dentro da transacao com lock da arte (T-34-08).
- Chave `ak_` agency-wide alcanca qualquer arte por id (T-34-09).
- Corrida edicao x agendamento coberta no envio por `arte_nao_aprovada`.

### Follow-ups fora de escopo

- `POST /artes` com enum invalido ainda responde 500 (o PATCH ja tem guard 400).
- A UI admin de artes nao adota a regra de volta para `pending` (motivo em 34-RESEARCH).
- Comentario em `cross_client_isolation_test.rb` ainda cita o nome antigo `scoped_active_groups` (so comentario; o metodo agora e `scoped_eligible_groups`), mantido para nao alterar o cabecalho dos testes existentes.

## Itens de verificacao humana (UAT de fim de fase)

1. **Painel admin, Grupos do WhatsApp:** com cliente conectado, desmarcar um grupo e "Salvar selecao"; abrir "Nova divulgacao". Esperado: aviso "Selecao de grupos salva...", checkbox desmarcado apos reload, grupo ausente do formulario. Desmarcar todos: estado vazio "Nenhum grupo escolhido para divulgacao." com link "Escolher grupos" e botao "Agendar divulgacao" desabilitado; layout sem quebra em mobile.
2. **Sync real pela chave ak_ (cliente de TESTE):** `POST .../whatsapp_groups/sync` -> 202; segundo POST imediato -> 409 `sync_in_progress`; polling de `GET ...?selected=all` ate `meta.sync.syncing` false; `synced_at` atualizado, `error` nulo, grupos existentes continuam `selected: true`, novos chegam `false`.
3. **Troca de arquivo no storage real:** `PATCH /artes/:id` com `-F media_file=@outra-imagem.jpg`; 200 com `media_source_type: "upload"`, `status: "pending"`, `meta.returned_to_pending: true`; nova `media_url` abre a imagem nova; objeto antigo some do bucket pelo PurgeJob. Apagar a arte de teste depois.
4. **Producao:** `bin/rails db:migrate`; comparar `WhatsappGroup.count` com `WhatsappGroup.where(selected: true).count` (devem ser iguais apos a migracao); respostas antigas com `source` client.

## Deviations from Plan

Nenhuma de escopo. Plano executado como escrito; o unico ajuste foi de conteudo da doc (fluxo de reaprovacao, descrito acima), decorrente da conferencia contra o model.

## Known Stubs

Nenhum.

## Threat Flags

Nenhum novo alem do threat_model do plano (T-34-24..T-34-27 e T-34-SC mitigados: teste de sincronia piso 17 e de termos, 4 testes de isolamento, gates de escopo e `git diff --quiet` em Gemfile/Gemfile.lock).

## Self-Check: PASSED

- docs/api-ia.md, docs_controller_test.rb e cross_client_isolation_test.rb existem; commits e060488 e 17165ae sao ancestrais de HEAD; `commits: 2` medido por `git rev-list --count` a partir de `plan_head_before`.
