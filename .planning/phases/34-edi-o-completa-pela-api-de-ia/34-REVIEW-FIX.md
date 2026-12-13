---
phase: 34-edi-o-completa-pela-api-de-ia
fixed_at: 2026-12-12T18:00:00Z
review_path: .planning/phases/34-edi-o-completa-pela-api-de-ia/34-REVIEW.md
iteration: 1
findings_in_scope: 5
fixed: 5
skipped: 0
status: all_fixed
---

# Phase 34: Code Review Fix Report

**Fixed at:** 2026-12-12
**Source review:** .planning/phases/34-edi-o-completa-pela-api-de-ia/34-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 5 (WR-01..WR-05; os Info IN-01..IN-05 ficaram fora do escopo pedido)
- Fixed: 5
- Skipped: 0

Nenhuma decisao travada do 34-CONTEXT.md foi alterada (D-02, D-03, D-04, D-10, D-11 e D-12 seguem como estavam).

## Fixed Issues

### WR-01: Corrida entre PATCH da arte e criacao de divulgacao deixa divulgacao agendada sobre arte editada

**Files modified:** `app/controllers/api/v1/ai/divulgacoes_controller.rb`, `app/controllers/admin/divulgacoes_controller.rb`,
`test/controllers/api/v1/ai/divulgacoes_controller_test.rb`, `test/controllers/admin/divulgacoes_controller_test.rb`
**Commit:** 90abe8d
**Status:** fixed: requires human verification (correcao de concorrencia/logica)
**Applied fix:** os dois `create` (API de IA e admin) agora fazem `Arte.transaction { arte.lock!; build; save }`. O
`lock!` e o mesmo FOR UPDATE do PATCH e recarrega o status, entao uma das duas portas espera a outra: o PATCH ve a
divulgacao (422) ou a validacao `arte_deve_estar_aprovada` ve a arte `pending` (422). O `DispatchJob` continua fora da
transacao (fila em outro banco). A ordem dos erros (404 da arte, 400 de ids malformados, 404 de grupos) foi mantida
porque o lock vem depois dos `find`s.
**Testes:** a corrida e simulada de forma deterministica com um subscriber de `sql.active_record` que, logo depois do
SELECT da arte, grava `pending` (como um PATCH concorrente); a API devolve 422 "nao esta aprovada" e o admin recarrega o
form sem arte aprovada, ambos sem linhas nem jobs. Outro teste confirma que o `FOR UPDATE` da arte vem antes do INSERT
da divulgacao. Os novos testes falham sem a correcao.

### WR-02: PATCH em lote ignora silenciosamente listas malformadas e aplica so a parte valida

**Files modified:** `app/controllers/api/v1/ai/clients_controller.rb`, `docs/api-ia.md`,
`test/controllers/api/v1/ai/clients_controller_test.rb`
**Commit:** 6e6d3f3
**Applied fix:** o `params.permit` foi trocado por `raw_id_list`, que valida o tipo cru antes de qualquer efeito: cada
chave presente precisa ser Array de String/Integer; escalar, objeto, lista de listas ou lista de objetos viram 400
`bad_request` e nada muda. Chave ausente ou `null` continua valendo como lista vazia (a outra lista e aplicada).
`docs/api-ia.md` descreve o novo 400 (o teste de sincronia rotas e docs continua passando).
**Observacao:** `null` dentro de uma lista (`[1, null]`) e removido pelo proprio Rails (deep munge) antes de chegar ao
controller; nao e distinguivel e fica fora do que a correcao consegue cobrir.
**Testes:** 6 corpos malformados combinados com a outra lista valida (400, nenhum grupo muda) e `null` aceito como
ausente. Falha sem a correcao.

### WR-03: GroupSelection#apply nao e "tudo ou nada" sob concorrencia e update_whatsapp_group pode dar 500

**Files modified:** `app/services/whatsapp/group_selection.rb`, `app/controllers/api/v1/ai/clients_controller.rb`,
`test/services/whatsapp/group_selection_test.rb` (novo), `test/controllers/api/v1/ai/clients_controller_test.rb`
**Commit:** 8469bdc
**Status:** fixed: requires human verification (correcao de concorrencia/logica)
**Applied fix:** dentro da transacao as linhas sao travadas com `FOR UPDATE` em ordem de id e a conferencia usa o mesmo
conjunto travado (o sync passa a esperar o commit; se ja desativou o grupo, o `WHERE active` o exclui e cai em 404).
Alem do lock do reviewer, cada `update_all` tem o numero de linhas gravadas conferido: se divergir, levanta
`RecordNotFound` e a transacao desfaz tudo (defesa em profundidade). O resultado e carregado dentro da transacao.
No controller, `update_whatsapp_group` levanta `RecordNotFound` quando o grupo nao volta (404 em vez de
`NoMethodError`/500).
**Testes:** arquivo novo do servico (ordem do lock, escopo, rollback do lote, corrida do sync simulada por subscriber) e
um teste de controller para o 404 quando o grupo e desativado no meio da chamada. Os que cobrem a correcao falham sem
ela.
**Observacao:** a corrida real entre duas conexoes nao e reproduzivel em teste transacional (uma conexao so); o lock e
comprovado pela ordem das consultas SQL e a divergencia de linhas gravadas pela simulacao.

### WR-04: Formulario do admin reaplica a selecao velha e pode reabilitar um grupo que a IA acabou de desmarcar

**Files modified:** `app/controllers/admin/whatsapp_groups_controller.rb`,
`app/views/admin/whatsapp_groups/_selection_form.html.erb`, `test/controllers/admin/whatsapp_groups_controller_test.rb`
**Commit:** f07a08b
**Status:** fixed: requires human verification (correcao de logica e de contrato do formulario)
**Applied fix:** o form passa a enviar tambem o estado de quando a pagina foi renderizada
(`originally_selected_ids[]`, com um valor vazio sentinela para a chave existir sempre). O controller grava so a
diferenca: `changed_on = (marcados - originais) & pagina`, `changed_off = (originais - marcados) & pagina`. Um grupo que
a IA desmarcou e que o admin nao tocou nao volta a ser elegivel. Sem a chave (aba aberta antes desta versao ou POST
manual) a requisicao e recusada com alerta "A pagina de grupos esta desatualizada" e nada e gravado; sem mudancas, aviso
"Nenhuma alteracao para salvar". A opcao "rejeitar por `updated_at`" do reviewer nao foi usada.
**Testes:** os testes existentes de `update_selection` foram ajustados ao novo contrato; novos testes cobrem o cenario
da IA desmarcando durante a edicao, a decisao consciente do admin, o save sem mudanca, a chave ausente e um round-trip
que le o HTML renderizado e reenvia os campos como o navegador. 3 dos 4 testes novos falham sem a correcao (o outro
documenta comportamento que ja valia).

### WR-05: Upload ao storage dentro da transacao com FOR UPDATE segura a linha da arte e uma conexao do pool

**Files modified:** `app/controllers/api/v1/ai/artes_controller.rb`, `test/controllers/api/v1/ai/artes_controller_test.rb`
**Commit:** c2184d3
**Status:** fixed: requires human verification (reordenacao de fluxo com lock e storage)
**Applied fix:** `update` agora monta o blob (checksum), valida a edicao (tipo, tamanho, arquivo OU link) numa
pre-validacao com `reload` e envia o arquivo ao storage ANTES de abrir o `with_lock`. Dentro do lock ficam so a
checagem `locked_by_divulgacao?`, a atribuicao, `return_to_pending_if_content_changed`, `validate!` e `save!`. Uma
checagem barata de divulgacao antes do upload evita enviar 50 MB para uma arte bloqueada; a que vale continua dentro do
lock. Se o lock recusar (divulgacao criada durante o upload) ou o save falhar, `discard_uploaded_blob` apaga o arquivo
orfao. O contrato (503 `storage_unavailable`, 422 por campo, 400 de media_file) nao mudou. O helper `swap_media` passou a
receber o blob e foram extraidos `build_blob`, `upload_blob` e `assign_edit`.
**Testes:** quatro testes novos: o upload roda com o mesmo `open_transactions` de fora do lock, arquivo invalido e arte
bloqueada nao enviam nenhum byte e uma divulgacao criada durante o upload da 422 e apaga o arquivo do storage. Os dois
primeiros relevantes falham sem a correcao.

## Skipped Issues

Nenhum.

## Verification

Onde rodou: checkout principal (`workflow.use_worktrees: false`, sem worktree), banco `calendario_livia_test_bot` pela
receita local `tmp/ai_upload_test.sh`.

- `ruby -c` em todos os `.rb` alterados: ok.
- `bundle exec rubocop` (projeto inteiro, 179 arquivos): 0 ofensas.
- `bundle exec brakeman`: 0 warnings (1 ignorado ja existente).
- Regressao ampla (todos os `*_test.rb` exceto `test/system`): 759 runs, 3245 assertions, 0 failures, 0 errors, 0 skips.
  Os testes de sistema (navegador) nao rodam localmente.
- Cada teste novo de corrida/lock foi verificado contra o codigo antigo (stash do arquivo de app): falha sem a correcao,
  passa com ela.

---

_Fixed: 2026-12-12_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
