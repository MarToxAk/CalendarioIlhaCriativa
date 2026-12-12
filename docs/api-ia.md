# API de IA — Calendário de Aprovação de Artes

Documentação para agentes de IA que operam o sistema. Base: `/api/v1/ai`.
Este texto também é servido por `GET /api/v1/ai/docs` (exige a mesma chave).

## 1. Regras que você precisa seguir

1. **Confirme com o humano antes de agendar.** `POST /divulgacoes` agenda de verdade e dispara mensagens
   em grupos reais de WhatsApp no horário combinado. Não existe rascunho, simulação nem campo de confirmação.
2. **O POST de divulgação não é idempotente.** Se uma chamada deu timeout, **não repita às cegas**:
   isso criaria uma segunda divulgação e cada grupo receberia duas mensagens. Primeiro liste as
   divulgações do cliente com `status=agendada` (seção 5.1) e veja se a sua já existe.
3. **Nunca invente ids.** Use sempre ids devolvidos pela API (`client_id`, `arte_id`, ids de grupo).
4. **Um cliente por vez.** Arte e grupos são resolvidos pelo cliente informado. Um id de outro cliente
   responde 404, sem revelar de quem é.
5. **A arte pode ser editada e aprovada pela API; não existe exclusão.** Divulgações só podem ser criadas,
   consultadas e canceladas. Não existe alteração de horário (veja "Reagendar", seção 4).
6. **Editar devolve a arte para aprovação.** Mudar legenda, link, tipo de mídia ou arquivo coloca a arte em `pending`
   e a resposta traz `meta.returned_to_pending`. Quando for `true`, a arte precisa ser aprovada de novo (seção 5.2).
7. **Arte em divulgação não é editável.** Com divulgação agendada, em andamento ou concluída, o PATCH é 422. Cancele a
   divulgação agendada ou crie outra arte.
8. **Aprovar ou pedir alteração em nome do cliente só depois de confirmar com o humano.** A resposta fica registrada
   com `"source": "ai"` e vale como decisão do cliente.
9. **Escolher grupos muda quem recebe as próximas divulgações.** Confirme com o humano antes de marcar ou desmarcar
   (seção 5.3). Só grupos ativos e escolhidos aceitam divulgação.

## 2. Autenticação

Todo pedido leva o header:

```
Authorization: Bearer ak_...
```

- A chave começa com `ak_` e é única para a agência toda (enxerga todos os clientes).
- Sem chave, chave sem o prefixo `ak_` ou chave errada: `401 unauthorized`.
- Envie `Content-Type: application/json` nos POST com corpo. A única exceção é o `POST /artes` com arquivo,
  que usa `multipart/form-data` (seção 5.2): não defina esse header à mão, porque o cliente HTTP escolhe
  o boundary sozinho.

## 3. Formato das respostas

Todas as respostas JSON usam o mesmo envelope:

```json
{ "data": { }, "meta": { }, "errors": [ ] }
```

Em erro, `data` é `null` e `errors` traz objetos `{ "code", "detail", "field" }` (`field` só em 422).

| Status | `code` | Quando |
|---|---|---|
| 400 | `bad_request` | Parâmetro ausente, malformado ou filtro inválido; também `media_file` que não seja um arquivo enviado em multipart, PATCH sem nenhum campo para alterar e lote de grupos inválido |
| 401 | `unauthorized` | Chave ausente ou inválida |
| 404 | `not_found` | Recurso inexistente, ou id de outro cliente |
| 404 | `page_out_of_range` | `page` maior que o total de páginas |
| 409 | `sync_in_progress` | Já há uma sincronização de grupos em andamento para a conexão do cliente |
| 422 | `validation_error` | Regra de negócio falhou (ver `detail` e `field`). Inclui a edição bloqueada por divulgação (`field: "base"`), `mark_revised` fora de `change_requested` (`field: "status"`), aprovação de arte que não está `pending`/`revised` (`field: "arte"`) e sync de cliente sem WhatsApp conectado (`field: "base"`) |
| 429 | `too_many_requests` | Limite de 60 pedidos por minuto por chave. Aguarde e tente de novo |
| 503 | `enqueue_failed` | O disparo da divulgação ou a sincronização de grupos não pôde ser enfileirado. Na divulgação, ela foi cancelada e nada ficou agendado; no sync, nada ficou em andamento. Nos dois casos é seguro tentar de novo |
| 503 | `storage_unavailable` | O arquivo da arte não pôde ser gravado. No `PATCH`, **nada foi alterado**. No `POST`, em geral **nada foi criado** e é seguro tentar de novo; se o `detail` disser que a arte pode ter ficado criada, não repita às cegas: avise o humano |

**Paginação:** `?page=1&per_page=25` (padrão 25, máximo 100). A resposta traz em `meta.pagination`:
`page`, `per_page`, `total_count`, `total_pages`. `page` inválido (`abc`, `0`, `-1`) é 400.

**Datas:** `YYYY-MM-DD` nos filtros. Horários de agendamento em ISO 8601 **com offset**, por exemplo
`2026-11-20T14:00:00-03:00`.

## 4. Fluxos recomendados

### Divulgar uma arte

Se a arte ainda não existe, crie-a com `POST /artes` enviando o arquivo (seção 5.2). Ela nasce `pending` e precisa ser
aprovada antes de aparecer no passo 1. O cliente aprova pelo link; a IA só aprova em nome dele com confirmação do humano.

1. `GET /artes?from=...&to=...&client_id=...` — encontre a arte aprovada (sem o parâmetro `status`, só aprovadas aparecem).
2. `GET /clients/:id/whatsapp_groups` — descubra os ids dos grupos. Por padrão só aparecem os grupos **escolhidos**
   para divulgação, que são os únicos aceitos em `whatsapp_group_ids`.
3. **Confirme com o humano**: qual arte, quais grupos, que dia e hora.
4. `POST /divulgacoes` — agende.
5. `GET /divulgacoes/:id` — acompanhe o disparo (polling) até `concluida`.
6. Se precisar desistir antes do horário: `POST /divulgacoes/:id/cancel`.

### Editar e reaprovar

1. `PATCH /artes/:id` — envie só o que muda. Se a resposta trouxer `meta.returned_to_pending: true`, a arte voltou para `pending`.
   Se der 422 com `field: "base"`, a arte está em divulgação: veja "Reagendar".
2. `GET /artes/:id` — confira o estado final da arte (legenda, `status`, `media_url`).
3. Aguarde o cliente aprovar pelo link. Ou, **só com confirmação do humano**,
   `POST /artes/:arte_id/approval_responses` com `decision: "approved"` (registra `"source": "ai"`).
4. Se o cliente pediu alteração (`change_requested`): corrija com `PATCH /artes/:id`. Se mudou legenda, link, tipo ou
   arquivo, a arte já volta para `pending`. Se mudou só título, datas ou plataforma, ela segue `change_requested`:
   marque `POST /artes/:id/mark_revised` (vira `revised`). Nos dois casos a arte volta a aceitar resposta de aprovação.
5. Uma divulgação criada antes da edição continua apontando para a arte: crie uma nova com `POST /divulgacoes` quando a arte for aprovada de novo.

### Escolher os grupos

1. `POST /clients/:id/whatsapp_groups/sync` — atualiza a lista com o WhatsApp (202). Se vier 409 `sync_in_progress`,
   já há uma em andamento: não repita, só espere.
2. `GET /clients/:id/whatsapp_groups?selected=all` — repita até `meta.sync.syncing` ser `false` e confira `meta.sync.error`.
3. `GET /clients/:id/whatsapp_groups?selected=false` — veja os grupos que ainda não foram escolhidos (os novos chegam assim).
4. **Confirme com o humano** quais grupos devem receber divulgações.
5. `PATCH /clients/:id/whatsapp_groups` com `selected_ids` e `unselected_ids` (ou `PATCH /clients/:id/whatsapp_groups/:group_id`
   para um grupo só). Confira com `GET /clients/:id/whatsapp_groups`.

### Reagendar

Para mudar o horário de uma divulgação agendada, **cancele e crie outra**. Não existe alteração de horário porque o
disparo já fica enfileirado para o horário original.

1. **Confirme com o humano** o novo dia e hora.
2. `POST /divulgacoes/:id/cancel` — confira o `status` da resposta. Se vier `em_andamento` ou `concluida`, o
   cancelamento não valeu: **não crie outra divulgação sem falar com o humano**, ou os grupos recebem a mensagem duas vezes.
3. `POST /divulgacoes` com o novo `scheduled_for`, a mesma `arte_id` e os mesmos grupos.
4. `GET /divulgacoes?client_id=...&status=agendada` — confira que há uma só agendada para a arte.

## 5. Endpoints

### 5.1 Divulgações

#### `GET /divulgacoes` — listar as divulgações de UM cliente

| Parâmetro | Obrigatório | Descrição |
|---|---|---|
| `client_id` | **sim** | Cliente. Ausente ou malformado: 400. Inexistente: 404 |
| `status` | não | `agendada`, `em_andamento`, `concluida` ou `cancelada`. Outro valor: 400 |
| `from`, `to` | não | Intervalo inclusivo sobre `scheduled_for`, `YYYY-MM-DD`. Aceita só um extremo. O dia inteiro de `to` entra. `from` depois de `to`: 400 |
| `page`, `per_page` | não | Paginação |

Ordenação: `scheduled_for` crescente (as próximas primeiro). Resposta 200:

```json
{
  "data": [
    {
      "id": 41,
      "client_id": 7,
      "arte_id": 112,
      "status": "agendada",
      "scheduled_for": "2026-11-20T14:00:00.000-03:00",
      "created_at": "2026-11-07T10:02:11.000-03:00",
      "updated_at": "2026-11-07T10:02:11.000-03:00",
      "grupos": [
        {
          "group_name": "Clientes VIP",
          "remote_jid": "120363000000000001@g.us",
          "status": "pendente",
          "sent_at": null,
          "error_code": null
        }
      ]
    }
  ],
  "meta": { "pagination": { "page": 1, "per_page": 25, "total_count": 1, "total_pages": 1 } },
  "errors": []
}
```

Status do grupo (`grupos[].status`): `pendente`, `enviado`, `falhou`, `incerto`.
`incerto` significa que o envio pode ou não ter chegado: avise o humano, não reenvie por conta própria.

#### `GET /divulgacoes/:id` — consultar uma divulgação

Devolve o mesmo objeto da listagem (um só, em `data`). É por aqui que você acompanha o progresso.
Id inexistente: 404.

#### `POST /divulgacoes` — agendar (cria e enfileira o disparo)

Corpo JSON:

```json
{
  "client_id": 7,
  "arte_id": 112,
  "scheduled_for": "2026-11-20T14:00:00-03:00",
  "whatsapp_group_ids": [3, 9]
}
```

| Campo | Regra |
|---|---|
| `client_id` | Obrigatório. Nunca é inferido da arte |
| `arte_id` | Obrigatório. A arte precisa ser do cliente informado |
| `scheduled_for` | Obrigatório, ISO 8601 com offset, **no futuro** |
| `whatsapp_group_ids` | Lista de ids numéricos obtidos em `/clients/:id/whatsapp_groups`. Pelo menos um. Id não numérico: 400. Grupo inexistente, inativo, não escolhido ou de outro cliente: 404 |

Resposta 201 com a divulgação criada (`status: "agendada"`, um item de `grupos` por grupo, todos `pendente`).
O campo `status` não pode ser enviado: a divulgação nasce sempre agendada.

Erros 422 mais comuns (leia `errors[].detail`, em português):

- *Informe a data e hora do envio.* / *A data e hora do envio precisam estar no futuro.*
- *A arte selecionada não está aprovada.* Só artes aprovadas podem ser divulgadas.
- *Esta arte usa um link externo. Faça o upload do arquivo na arte antes de agendar.* Veja a nota da seção 5.2.
- *O arquivo tem X, acima do limite de 16 MB que o WhatsApp aceita para mídia.*
- *Selecione ao menos um grupo para a divulgação.*

503 `enqueue_failed`: nada ficou agendado, e é seguro tentar de novo.

#### `POST /divulgacoes/:id/cancel` — cancelar

Sem corpo. Idempotente e sempre 200 com o estado atual:

- divulgação `agendada` passa para `cancelada`;
- qualquer outro status (`em_andamento`, `concluida`, já `cancelada`) não muda nada.

Confira o `status` da resposta: se vier `em_andamento` ou `concluida`, **o cancelamento não valeu**
e as mensagens seguem (ou já foram) enviadas.

### 5.2 Artes

#### `GET /artes` — listar artes

| Parâmetro | Obrigatório | Descrição |
|---|---|---|
| `from`, `to` | **sim** | Intervalo de `scheduled_on`, `YYYY-MM-DD`. Falta de qualquer um: 400. `from` depois de `to`: 400 |
| `client_id` | não | Filtra por cliente |
| `status` | não | `pending`, `approved`, `change_requested` ou `revised`. Padrão: `approved`. Outro valor: 400 |
| `page`, `per_page` | não | Paginação |

Sem `status`, só devolve artes `approved`; use `status=pending` para achar as artes que aguardam aprovação. Ordem
crescente de `scheduled_on`. Cada item:

```json
{
  "id": 112, "title": "Promo de novembro", "caption": "Texto da legenda",
  "scheduled_on": "2026-11-20", "approval_deadline": null,
  "platform": "instagram", "media_type": "image", "status": "approved",
  "client_id": 7, "media_url": "https://...", "media_source_type": "upload",
  "created_at": "...", "updated_at": "..."
}
```

`platform`: `instagram`, `facebook`, `linkedin`, `whatsapp`. `media_type`: `image`, `video`, `caption_only`.
`status`: `pending`, `approved`, `change_requested`, `revised`. `media_source_type`: `upload`, `link` ou `null`.

#### `GET /artes/:id` — consultar uma arte

Devolve a arte em `data` (mesmo objeto do `POST /artes`), em **qualquer status**. Use depois de editar para
conferir o estado. Id inexistente: 404.

#### `PATCH /artes/:id` — editar uma arte

`PUT /artes/:id` é aceito como sinônimo do PATCH. Envie só os campos que quer mudar (JSON):

| Campo | Descrição |
|---|---|
| `caption`, `title` | Texto da legenda e título |
| `scheduled_on`, `approval_deadline` | Datas, `YYYY-MM-DD` |
| `platform` | `instagram`, `facebook`, `linkedin` ou `whatsapp` |
| `media_type` | `image`, `video` ou `caption_only` |
| `external_url` | Link da mídia (começa com `http://` ou `https://`) |

`client_id` e `status` não são aceitos (são ignorados): a arte não troca de cliente e o status só muda pelas
respostas de aprovação.

**Volta para aprovação:** se `caption`, `external_url` ou `media_type` mudarem, a arte volta para `pending` e o
histórico de respostas de aprovação é mantido. A resposta traz `meta.returned_to_pending` (`true` ou `false`):
quando `true`, a arte precisa ser aprovada de novo. Mudar só `title`, datas ou `platform` não altera o status.

**Trocar a mídia:** envie o arquivo novo em `multipart/form-data`, no campo `media_file` (mesmas regras do
`POST /artes`: tipos, menos de 50 MB, identificação pelo conteúdo). O arquivo antigo é removido do storage depois
da gravação. Trocar link por arquivo, arquivo por arquivo ou arquivo por `external_url` segue a regra *arquivo OU
link*: arquivo e `external_url` juntos no mesmo PATCH são 422 *Use arquivo OU link externo, não ambos*. Trocar o
arquivo também faz a arte voltar para `pending`.

```bash
curl -X PATCH "$BASE/api/v1/ai/artes/112" \
  -H "Authorization: Bearer ak_..." -F caption="Nova legenda" -F media_file=@arte-nova.jpg
```

**Arte em divulgação:** com divulgação `agendada`, `em_andamento` ou `concluida`, o PATCH é 422 `validation_error`
com `field: "base"` e nada muda. Cancelando a divulgação agendada (`POST /divulgacoes/:id/cancel`) a edição é liberada.
Depois de editar uma arte já usada, crie uma nova divulgação quando ela for aprovada de novo.

**Erros:** 400 `bad_request` sem nenhum campo para alterar, com `platform`/`media_type` fora da lista ou com
`media_file` que não é um arquivo; 404 para id inexistente; 422 `validation_error` quando uma regra da arte falha
(tipo ou tamanho inválido têm `field: "media_file"`); 503 `storage_unavailable` quando o arquivo novo não pôde ser
gravado: nesse caso **nada foi alterado** (legenda, status e arquivo antigo seguem como estavam) e é seguro tentar de novo.

#### `POST /artes/:id/mark_revised` — marcar como revisada

Sem corpo. Só vale para arte `change_requested` (o cliente pediu alteração): ela passa para `revised`, como no painel.
Em qualquer outro status: 422 `validation_error` com `field: "status"`. Id inexistente: 404. Resposta 200 com a arte.
Depois de `revised`, a arte pode receber uma nova resposta de aprovação.

#### `GET /artes/:arte_id/approval_responses` — histórico de aprovação

Lista as respostas da arte, da mais recente para a mais antiga, em `data`; `meta.arte_status` traz o status atual.
Cada item:

```json
{ "id": 9, "arte_id": 112, "decision": "approved", "comment": null, "source": "ai",
  "responded_at": "2026-11-07T10:02:11.000-03:00", "created_at": "2026-11-07T10:02:11.000-03:00",
  "arte_status": "approved" }
```

`source`: `client` (decisão do cliente pelo portal, inclusive todo o histórico anterior) ou `ai` (registrada por esta API).
Arte inexistente: 404.

#### `POST /artes/:arte_id/approval_responses` — aprovar ou pedir alteração

Corpo JSON:

| Campo | Regra |
|---|---|
| `decision` | **Obrigatório.** `approved` ou `change_requested`. Ausente ou outro valor: 400 |
| `comment` | Opcional. Motivo do pedido de alteração |

A arte precisa estar `pending` ou `revised`; em qualquer outro status a resposta é 422 `validation_error` com
`field: "arte"` e nada é gravado. Resposta 201 com o item acima (`source: "ai"` e `arte_status` já atualizado:
`approved` ou `change_requested`). A resposta dispara os mesmos avisos do painel de administração.

**Reaprovar uma arte:** `PATCH /artes/:id` com a nova legenda (a arte volta para `pending`), depois
`POST /artes/:arte_id/approval_responses` com `decision: "approved"`. O histórico mantém as duas respostas.

#### `POST /artes` — criar uma arte

| Parâmetro | Obrigatório | Descrição |
|---|---|---|
| `client_id` | **sim** | Cliente dono da arte |
| `scheduled_on` | **sim** | Data da postagem, `YYYY-MM-DD` |
| `platform` | **sim** | `instagram`, `facebook`, `linkedin` ou `whatsapp` |
| `media_type` | **sim** | `image`, `video` ou `caption_only` |
| `media_file` | **um dos dois** | O arquivo da arte, em `multipart/form-data` |
| `external_url` | **um dos dois** | Link da mídia (começa com `http://` ou `https://`) |
| `title`, `caption`, `approval_deadline` | não | Texto e prazo de aprovação |

Envie **exatamente um** entre `media_file` e `external_url`. Sem nenhum dos dois, inclusive para `caption_only`,
a resposta é 422.

**Regras do upload:**

- Corpo `multipart/form-data`, com o arquivo no campo `media_file`.
- Tipos aceitos: `image/jpeg`, `image/png`, `image/gif`, `video/mp4` e `video/quicktime`. O tipo é identificado
  pelo conteúdo do arquivo, não só pela extensão.
- Tamanho: menos de 50 MB.
- Arquivo e `external_url` juntos: 422 *Use arquivo OU link externo, não ambos*.

Exemplo:

```bash
curl -X POST "$BASE/api/v1/ai/artes" \
  -H "Authorization: Bearer ak_..." \
  -F client_id=7 -F scheduled_on=2026-11-20 -F platform=instagram -F media_type=image \
  -F title="Promo de novembro" -F media_file=@arte.jpg
```

**Resposta 201:** a arte criada, com `status: "pending"`, `media_source_type: "upload"` e `media_url`. A `media_url`
é um link assinado de curta duração: serve para conferir o arquivo agora e **não deve ser guardada** (o fluxo de
divulgação usa o `arte_id`). O cliente aprova a arte pelo link; só depois ela aparece em `GET /artes` e pode ser
divulgada.

**Erros:**

- 422 `validation_error` com `field: "media_file"`: tipo ou tamanho inválido.
- 400 `bad_request`: `media_file` que não é um arquivo (por exemplo, um texto dentro de um JSON). Envie o arquivo em
  `multipart/form-data`.
- 503 `storage_unavailable`: o arquivo não pôde ser gravado. Quando o `detail` diz "nada foi criado", é seguro tentar
  de novo. Se o `detail` disser que a arte (com o id) pode ter ficado criada sem arquivo, a limpeza falhou: não repita
  às cegas, avise o humano para conferir (e remover) essa arte, senão um novo POST duplica.

> **Importante:** `external_url` sozinho continua aceito por compatibilidade, mas **arte com link externo não pode
> ser divulgada** (422 no `POST /divulgacoes`, seção 5.1) até um humano subir o arquivo na arte pelo painel. Sempre que
> possível, envie o arquivo. Se criar uma arte só com link, avise o humano disso.

> **Timeout:** o `POST /artes` não é idempotente. Se der timeout, não repita às cegas: a arte pode ter sido criada e,
> enquanto estiver `pending`, ela não aparece em `GET /artes` (que só lista aprovadas). Avise o humano.

### 5.3 Clientes

#### `GET /clients/:id/summary` — contagem de artes por status

```json
{ "data": { "client_id": 7, "total": 40, "approved_count": 25, "pending_count": 8,
            "change_requested_count": 4, "revised_count": 3 }, "meta": {}, "errors": [] }
```

#### `GET /clients/:id/whatsapp_groups` — grupos de WhatsApp do cliente

Lista só os grupos **ativos** do cliente, lidos do cache local (não consulta o WhatsApp na hora).
Ordem: nome crescente, grupos sem nome por último. Paginado. Cada item:

```json
{ "id": 3, "remote_jid": "120363000000000001@g.us", "display_name": "Clientes VIP", "selected": true }
```

O `id` é o valor a enviar em `whatsapp_group_ids`. `selected` é a escolha de divulgação: só grupos ativos **e**
escolhidos (`selected: true`) aceitam divulgação. Cliente sem WhatsApp conectado: 200 com lista vazia
(avise o humano que o cliente precisa parear o WhatsApp no painel antes).

Parâmetro opcional `selected`: `true` (padrão, só os escolhidos, os ids válidos para `whatsapp_group_ids`), `false`
(só os desmarcados) ou `all` (os dois, com o flag em cada item). Outro valor: 400 `bad_request`. Grupos inativos nunca
são listados. Os grupos novos trazidos pela sincronização com o WhatsApp chegam **desmarcados**
(`selected: false`) e a sincronização nunca desfaz uma escolha já feita.

A resposta traz também o estado da sincronização em `meta.sync`, para acompanhar por polling depois do `POST .../sync`:

```json
{ "data": [ ], "meta": { "pagination": { }, "sync": { "syncing": false, "synced_at": "2026-12-12T14:05:00Z", "error": null } }, "errors": [ ] }
```

`syncing` é `true` enquanto a sincronização roda; `synced_at` é o fim da última sincronização bem-sucedida (`null` se
nunca houve); `error` é um código curto da última falha (por exemplo `not_connected` ou `transient`) ou `null`.

#### `POST /clients/:id/whatsapp_groups/sync` — sincroniza os grupos com o WhatsApp

Sem corpo. Dispara a mesma sincronização do botão **Sincronizar** do painel: busca a lista atual de grupos no WhatsApp
em segundo plano (pode levar até cerca de 40 segundos). Acompanhe por `GET /clients/:id/whatsapp_groups` até
`meta.sync.syncing` voltar a `false`; os grupos **novos** chegam desmarcados (`selected: false`) e só entram em
divulgações depois de marcados.

- 202 com o estado do sync em `data` (`syncing`, `synced_at`, `error`).
- 409 `sync_in_progress` se já há sincronização em andamento (inclusive pedida por outro cliente da mesma conexão, ou
  um pedido repetido em menos de 15 segundos). Espere e consulte `meta.sync`; não repita em seguida.
- 422 `validation_error` (`field: "base"`) se o cliente não tem WhatsApp conectado: avise o humano para parear o
  número no painel.
- 503 `enqueue_failed` se a sincronização não pôde ser enfileirada; nada ficou em andamento e é seguro tentar de novo.
- 404 para cliente inexistente.

#### `PATCH /clients/:id/whatsapp_groups/:group_id` — marca ou desmarca um grupo para divulgação

Corpo: `{ "selected": false }` (aceita `true` ou `false`, também como texto `"true"`/`"false"`). Só grupos **ativos** do
próprio cliente podem ser marcados ou desmarcados.

- 200 com o grupo (mesmo formato do item acima, já com o novo `selected`).
- 400 `bad_request` se `selected` estiver ausente ou não for `true`/`false`.
- 404 para grupo de outro cliente, inativo, inexistente, cliente sem WhatsApp ou `group_id` não numérico.

#### `PATCH /clients/:id/whatsapp_groups` — marca ou desmarca vários grupos de uma vez

Corpo: `{ "selected_ids": [3, 4], "unselected_ids": [5] }`. Aplica tudo ou nada: se um único id estiver fora do escopo
(grupo de outro cliente, inativo ou inexistente), responde 404 e **nenhum** grupo muda.

- 200 com a lista dos grupos afetados (mesmo formato dos itens acima, já com o novo `selected`).
- 400 `bad_request` para id não numérico, uma lista que não é lista (escalar, objeto ou item não escalar, mesmo que a
  outra lista seja válida: nada é aplicado pela metade), as duas listas vazias ou ausentes, o mesmo id nas duas listas
  ou mais de 500 ids no total.
- 404 para qualquer id fora do escopo do cliente ou cliente sem WhatsApp.

## 6. Limites

- 60 pedidos por minuto por chave (`429` além disso).
- `per_page` máximo 100.
- Arquivo da arte (`POST /artes` e `PATCH /artes/:id`): menos de 50 MB, nos tipos `image/jpeg`, `image/png`,
  `image/gif`, `video/mp4` e `video/quicktime`.
- Seleção de grupos em lote (`PATCH /clients/:id/whatsapp_groups`): até 500 ids por chamada, somando `selected_ids` e
  `unselected_ids`.
- Mídia de divulgação: até 16 MB. Um arquivo entre 16 e 50 MB é aceito no upload da arte, mas recusado no
  agendamento da divulgação (422).
- Um limite de tamanho de corpo no caminho até o app pode devolver 413 antes de a API responder. Se a resposta não
  trouxer o envelope JSON, avise o humano.
