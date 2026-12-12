---
phase: 34-edi-o-completa-pela-api-de-ia
reviewed: 2026-12-12T17:00:00Z
depth: standard
files_reviewed: 23
files_reviewed_list:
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
  - app/serializers/api/v1/ai/approval_response_serializer.rb
  - app/serializers/api/v1/ai/whatsapp_group_serializer.rb
  - app/services/whatsapp/group_selection.rb
  - app/services/whatsapp/group_sync_request.rb
  - app/services/whatsapp/group_synchronizer.rb
  - app/views/admin/divulgacoes/new.html.erb
  - app/views/admin/whatsapp_groups/_picker.html.erb
  - app/views/admin/whatsapp_groups/_selection_form.html.erb
  - app/views/admin/whatsapp_groups/index.html.erb
  - app/views/admin/whatsapp_groups/show.html.erb
  - config/routes.rb
  - db/migrate/20261212140000_add_source_to_approval_responses.rb
  - db/migrate/20261212150000_add_selected_to_whatsapp_groups.rb
findings:
  critical: 0
  warning: 5
  info: 5
  total: 10
status: issues_found
---

# Phase 34: Code Review Report

**Reviewed:** 2026-12-12
**Depth:** standard
**Files Reviewed:** 23
**Status:** issues_found

## Summary

Foram revisados os commits após `3b258bc` até HEAD (edição de arte pela API de IA, aprovação/mark_revised, seleção e
sincronização de grupos, parity no admin). Apoio de verificação: `rubocop` nos 52 arquivos de `app/controllers`,
`app/models`, `app/services/whatsapp`, `app/serializers`, `config/routes.rb` e nas duas migrations (0 ofensas),
`brakeman` (0 warnings) e `bin/rails routes` (as 4 rotas novas de grupos e as de artes/approval_responses existem, sem
colisão de nome). A suíte não roda localmente (banco de teste de outro usuário), então nada foi executado em teste.
A referência `necessity-review.md` não foi lida neste passe; por isso não há avaliação de necessidade nem o campo
`necessity:` no frontmatter.

Pontos que resistiram à tentativa de quebrar:

- Isolamento cross-client: grupos são sempre resolvidos por `client.whatsapp_instance.whatsapp_groups` (API e admin);
  id de outro cliente, inativo, inexistente ou não numérico vira 404 genérico. Artes e respostas de aprovação são
  agência-wide por desenho (chave `ak_` única), sem vazamento entre clientes porque a chave é da agência.
- Mass assignment: `edit_params` não aceita `client_id` nem `status`; `source` não é permitido no portal do cliente
  (`response_params`) e a API de IA o fixa em `:ai`.
- `upsert_all(update_only: ...)` realmente preserva `selected` em conflito e só o INSERT de grupo novo usa `false`.
- Rollback de storage: o blob é enviado antes do `save!`, validado antes do envio, e o `discard_uploaded_blob` só apaga
  o arquivo se o blob não chegou ao banco.
- Regra "edição volta para pending": a arte só é regravada em `pending` quando legenda, link, tipo de mídia ou arquivo
  mudam; o histórico de `approval_responses` não é tocado; `SendToGroupJob` revalida `arte.approved?` no envio.

Não há achados críticos. Os cinco avisos são condições de corrida e casos em que uma entrada malformada ou um estado
velho altera silenciosamente quais grupos podem receber divulgação.

## Warnings

### WR-01: Corrida entre PATCH da arte e criação de divulgação deixa divulgação agendada sobre arte editada

**File:** `app/controllers/api/v1/ai/artes_controller.rb:162-167`, `app/models/divulgacao.rb:58,101-104`
**Issue:** O PATCH trava a linha da arte (`with_lock`) e checa `locked_by_divulgacao?`, mas a criação de divulgação
(`Api::V1::Ai::DivulgacoesController#create` e `Admin::DivulgacoesController#create`) não trava a arte: a validação
`arte_deve_estar_aprovada` lê a arte sem lock. Sequência possível: (1) POST /divulgacoes carrega a arte `approved` e
valida; (2) PATCH trava a arte, não vê divulgação, troca a legenda e grava `pending`; (3) o INSERT da divulgação
conclui. Resultado: divulgação `agendada` apontando para uma arte `pending` com legenda que o cliente nunca aprovou, e
a API responde 201. O `SendToGroupJob` revalida `arte.approved?` e marca `arte_nao_aprovada`, o que impede o envio
errado, mas a divulgação nasce quebrada e silenciosa para a IA.
**Fix:** Serializar as duas portas no mesmo lock. No create das duas controllers, travar a arte dentro de uma transação
antes de validar/salvar:
```ruby
Arte.transaction do
  arte = client.artes.lock.find(arte_id)   # mesmo FOR UPDATE do PATCH
  divulgacao = client.divulgacoes.new(arte: arte, scheduled_for: ...)
  # build dos grupos...
  divulgacao.save!
end
```
O enfileiramento do `DispatchJob` continua fora da transação (mantém o comentário sobre a fila em outro banco).

### WR-02: PATCH em lote ignora silenciosamente listas malformadas e aplica só a parte válida

**File:** `app/controllers/api/v1/ai/clients_controller.rb:136-138`
**Issue:** `params.permit(selected_ids: [], unselected_ids: [])` descarta sem aviso qualquer valor que não seja lista
de escalares (escalar no lugar da lista, objeto, lista de objetos). Com `{"selected_ids": "12", "unselected_ids": [3]}`
o servidor desmarca o grupo 3, ignora a seleção do 12 e responde 200. O próprio código documenta "um escalar no lugar da
lista conta como ausência", mas o efeito é uma operação parcial bem-sucedida, o mesmo risco que o POST de divulgações
evita de propósito ("o agente não pode agendar para menos grupos do que pediu"). Aqui o impacto é decidir quais grupos
podem receber envios.
**Fix:** Validar o tipo antes do `permit` e devolver 400:
```ruby
%i[selected_ids unselected_ids].each do |key|
  next unless params.key?(key)
  return bad_request("#{key} deve ser uma lista de ids.") unless params[key].is_a?(Array)
end
```
Itens não escalares dentro da lista (`[{"a":1}, 5]`) também são descartados pelo `permit`; comparar o tamanho da lista
bruta com o da permitida, ou checar `params[key].all? { |v| v.is_a?(String) || v.is_a?(Integer) }`.

### WR-03: `GroupSelection#apply` não é "tudo ou nada" sob concorrência e `update_whatsapp_group` pode dar 500

**File:** `app/services/whatsapp/group_selection.rb:22-32`, `app/controllers/api/v1/ai/clients_controller.rb:118-123`
**Issue:** A checagem `scope.where(id: all_ids).count < all_ids.size` e os `update_all` rodam sem travar as linhas.
O `GroupSynchronizer` desativa grupos (`update_all(active: false)`) em outra conexão; se um grupo for desativado entre a
contagem e o `update_all`, o `update_all` (escopado em `active_groups`) pula essa linha, nenhuma exceção é levantada e
o lote é aplicado pela metade com 200. Em `update_whatsapp_group` (um só id), a relação retornada fica vazia e
`groups.first` é `nil`, então `WhatsappGroupSerializer.serialize(nil)` levanta `NoMethodError` (500) em vez de 404.
**Fix:** Travar e conferir pelo mesmo conjunto dentro da transação, e falhar se o número de linhas atualizadas divergir:
```ruby
WhatsappGroup.transaction do
  locked = scope.where(id: all_ids).lock.order(:id).pluck(:id)
  raise ActiveRecord::RecordNotFound, "grupo nao encontrado" if locked.size < all_ids.size
  # update_all como hoje
end
```
No controller, `raise ActiveRecord::RecordNotFound if groups.first.nil?` antes de serializar.

### WR-04: Formulário do admin reaplica a seleção velha e pode reabilitar um grupo que a IA acabou de desmarcar

**File:** `app/controllers/admin/whatsapp_groups_controller.rb:43-60`, `app/views/admin/whatsapp_groups/_selection_form.html.erb:7,23`
**Issue:** O formulário envia o estado completo da página (`page_group_ids[]` mais os marcados) e o controller grava
`page_ids & marked` como selecionados e `page_ids - marked` como desmarcados. É last-write-wins sobre todos os grupos da
página, sem comparar com o estado atual. Se o admin abre a página, a IA desmarca o grupo X (ou o sync não o toca) e o
admin salva outra mudança, o checkbox de X ainda vem marcado e X volta a ser elegível para divulgação, sem nenhuma
ação consciente do admin. Como `selected` é o que decide para onde mensagens reais são enviadas, o erro é de segurança
operacional, não só de UX.
**Fix:** Enviar só o que o admin mudou. Guardar o estado original em um hidden por grupo (`was_selected[]`) ou usar
dois hidden fields (ids originais selecionados) e aplicar apenas a diferença entre original e marcado:
```ruby
changed_on  = (marked - originally_selected) & page_ids
changed_off = (originally_selected - marked) & page_ids
GroupSelection.new(@instance).apply(selected_ids: changed_on, unselected_ids: changed_off)
```
Alternativa mínima: rejeitar o salvamento (e recarregar) quando `updated_at` máximo da página for mais novo que o
momento de renderização enviado em um hidden.

### WR-05: Upload ao storage dentro da transação com `FOR UPDATE` segura a linha da arte e uma conexão do pool

**File:** `app/controllers/api/v1/ai/artes_controller.rb:162-185`
**Issue:** `swap_media` lê o arquivo inteiro para o checksum (`build_after_unfurling`) e `blob.upload_without_unfurling`
envia até 50 MB ao storage, ambos dentro de `arte.with_lock`. Durante esse tempo a linha da arte fica travada e uma
conexão de banco fica ocupada. Qualquer `Client::ResponsesController#create`, `ApprovalResponses#create` ou
`mark_revised` na mesma arte (todos usam `lock`) fica bloqueado até o fim do upload; com S3/MinIO lento ou instável, o
cliente final espera na tela de aprovação por causa de uma edição da IA. O código escolheu enviar antes do `save!`
para não gravar blob sem arquivo (34-RESEARCH, achado 3), o que é correto, mas dá para fazer isso fora do lock.
**Fix:** Construir o blob e fazer o upload antes de abrir a transação; dentro do `with_lock` ficam só a checagem
`locked_by_divulgacao?`, a atribuição, a validação e o `save!`. Se o lock falhar (`EditBlocked`), o
`discard_uploaded_blob` já cobre a limpeza do arquivo órfão. Validar tipo e tamanho do blob antes do upload (a validação
do model usa `blob.content_type`/`byte_size`, que já existem depois do `build_after_unfurling`).

## Info

### IN-01: Mudar `platform`, `scheduled_on` ou `approval_deadline` de arte aprovada não devolve para aprovação

**File:** `app/models/arte.rb:50-52,61-66`
**Issue:** `APPROVAL_CONTENT_ATTRIBUTES` cobre só `caption`, `external_url`, `media_type` e o arquivo. Uma arte aprovada
para Instagram pode ser movida para `whatsapp` ou para outra data pelo PATCH e continuar `approved`. A decisão está
documentada em `docs/api-ia.md` e no CONTEXT (D-02 fala em legenda e mídia), então não é bug de implementação, mas o
cliente aprovou aquela plataforma/data.
**Fix:** Se a regra de negócio quiser cobrir isso, incluir `platform` e `scheduled_on` na constante; senão, manter e
registrar a decisão explícita no CONTEXT para não ser lida como esquecimento.

### IN-02: Grupo reativado ou re-pareado volta elegível com a escolha antiga

**File:** `app/services/whatsapp/group_synchronizer.rb:48-53`, `app/controllers/admin/whatsapp_instances_controller.rb:116`
**Issue:** `update_only` preserva `selected` também na reativação. `unlink` só faz `update_all(active: false)`. Se o
cliente é desvinculado e pareado a outro número que está nos mesmos grupos (mesmo JID), ou se um grupo some e volta no
sync, ele retorna ativo e já `selected: true`, sem nova escolha. É coerente com "grupos existentes ficam
selecionados", mas contraria a intenção de "só entram os que o usuário/IA escolheu" após re-pareamento.
**Fix:** No `unlink` (e, se desejado, quando o sync reativa um grupo antes inativo) limpar a escolha:
`inst.whatsapp_groups.update_all(active: false, selected: false)`.

### IN-03: Edição que volta a `pending` não atualiza as telas em tempo real e a resposta da IA aparece como do cliente no admin

**File:** `app/models/arte.rb:61-66`, `app/models/approval_response.rb:8-11,43-65`, `app/views/admin/shared/_approval_toast.html.erb`
**Issue:** Só a transição para `revised` faz broadcast. Quando o PATCH leva `change_requested`/`revised`/`approved` para
`pending`, o badge do admin (`Arte.change_requested.count`) e os chips de calendário do admin e do cliente ficam velhos
até recarregar. Além disso, o toast, a linha de aprovações e o badge de decisão do admin mostram o nome do cliente e a
decisão sem usar `source`, então uma aprovação registrada pela IA aparece no painel como se o cliente a tivesse dado
(a origem só existe na API e no banco).
**Fix:** Mostrar `approval_response.source_ai?` ("Registrado pela IA") em `_approval_toast` e `admin/approvals/_approval_row`;
em `return_to_pending_if_content_changed`, ou no controller depois do `save!`, disparar o mesmo conjunto de streams de
chip/badge usado em `broadcasts_revised_to_all`.

### IN-04: `Api::V1::Ai::ArtesController#update` concentra transação, storage, rollback e mapeamento de erro

**File:** `app/controllers/api/v1/ai/artes_controller.rb:148-196`
**Issue:** O método tem cerca de 50 linhas com `begin`/`with_lock`/`rescue` aninhados, estado local mutável
(`returned`, `uploaded_blob`) e três classes de exceção internas só para escapar do lock. Já existem helpers de storage
(`swap_media`, `discard_uploaded_blob`, `storage_failure?`) que seriam naturais em um serviço (por exemplo
`Artes::Editor`), que também facilitaria testar a regra sem HTTP e corrigir o WR-05. `InvalidFilter` também é
declarada de novo em `DivulgacoesController`.
**Fix:** Extrair `Artes::Editor.call(arte, attrs:, upload:)` devolvendo `Result(returned_to_pending:)` e levantando
erros de domínio; o controller fica só com parâmetros e `render`. Mover `InvalidFilter` para o `Api::V1::Ai::BaseController`.

### IN-05: Todos os checkboxes de seleção compartilham o mesmo `id` HTML

**File:** `app/views/admin/whatsapp_groups/_group_row.html.erb:4`, `app/views/admin/whatsapp_groups/_selection_form.html.erb:23`
**Issue:** `check_box_tag "selected_group_ids[]", group.id, ...` gera o mesmo `id="selected_group_ids_"` para cada
linha da página (HTML inválido, falha de acessibilidade e de seletores de teste por id). O `<label>` envolve o input,
então o clique funciona, mas leitores de tela e `label for` ficam ambíguos.
**Fix:** Passar `id: "selected_group_#{group.id}"` ao `check_box_tag` no `_group_row` (e, no picker de divulgações, o
mesmo padrão para `whatsapp_group_ids[]`).

---

_Reviewed: 2026-12-12_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
