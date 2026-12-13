# Phase 34: Edição completa pela API de IA - Context

**Gathered:** 2026-12-12
**Status:** Ready for planning (decisões técnicas auto-aprovadas a pedido do usuário; D-10/D-11 vêm do usuário)

<domain>
## Phase Boundary

A IA (chave `ak_`, `/api/v1/ai/*`) passa a fazer tudo o que hoje só o admin faz na UI: editar a legenda de uma arte,
trocar a imagem, aprovar/reprovar/reaprovar, gerenciar divulgações e sincronizar os grupos de WhatsApp escolhendo
quais entram. Reaproveita fases 32 (divulgações na API de IA) e 33 (upload multipart). Sem mudança de regra de
negócio do model: a API é uma nova porta para as regras existentes.
</domain>

<decisions>
## Implementation Decisions

### Edição de arte
- D-01: `PATCH /api/v1/ai/artes/:id` aceita `caption` e `media_file` (multipart) e/ou `external_url`, com as mesmas
  regras do model (arquivo OU link, tipos e 50 MB da fase 33). Mesmo envelope/serializer do POST.
- D-02: Editar legenda ou mídia de uma arte volta o status para `pending` (volta para aprovação), mantendo o
  histórico de `approval_responses`. Regra única no model/serviço, usada também pela UI admin se couber sem regressão.
- D-03: Arte já usada em divulgação agendada/enviada: edição bloqueada com 422 `validation_error` (não alterar o
  que já foi/vai ser publicado). Cancelar a divulgação libera a edição.
- D-04: Trocar a mídia purga a anterior (como o admin faz) e respeita `check_editable` equivalente do admin.

### Aprovação via IA
- D-05: `POST /api/v1/ai/artes/:id/approval_responses` com `decision` (`approved`|`change_requested`) e `comment`,
  reaproveitando o model `ApprovalResponse` (mesma validação `arte_must_be_pending`, mesmos broadcasts).
- D-06: Reaprovar = a arte voltou a `pending` por edição (D-02) e recebe nova resposta. Também `POST .../mark_revised`
  espelhando o admin para `change_requested -> revised`.
- D-07: Listar `GET /api/v1/ai/artes/:id/approval_responses` (histórico). `GET /api/v1/ai/artes/:id` (show) para a
  IA conferir o estado depois de editar.
- D-08: A resposta registra a origem (IA) quando houver coluna/campo barato para isso; sem migration grande.

### Divulgações
- D-09: Fases 32/33 já cobrem index/show/create/cancel. Esta fase só fecha lacunas encontradas (ex.: reagendar =
  cancelar + criar, ou PATCH de horário se o model já suportar sem risco). Sem reescrever o motor de envio.

### Grupos de WhatsApp: sincronizar e ESCOLHER (decisão do usuário)
- D-10: Sincronizar traz a lista completa da Evolution para o cache local, mas só entram nas divulgações os grupos
  que o usuário/IA ESCOLHEU. Modelar a seleção sem quebrar o `active` atual (que significa "ainda existe na
  Evolution"): coluna nova de seleção (ex.: `enabled`/`selected`) com migration reversível; grupos existentes ficam
  selecionados para não mudar o comportamento atual.
- D-11: Endpoints IA: `POST /api/v1/ai/clients/:id/whatsapp_groups/sync` (dispara o job existente, mesmo guard de 15 s
  e de irmãs), `GET .../whatsapp_groups` passa a aceitar `selected=true|false|all` e devolver o flag, e
  `PATCH .../whatsapp_groups/:group_id` (ou lote por ids) marca/desmarca. Tudo escopado pela instância do cliente
  (isolamento cross-client da fase 31).
- D-12: A UI admin de grupos ganha o mesmo controle de escolha (checkbox/toggle) para paridade; divulgações só
  aceitam grupos selecionados e ativos.

### Transversais
- D-13: Throttle: os 60/min por chave do Rack::Attack continuam. Erros no envelope padrão (422/404/409).
- D-14: `docs/api-ia.md` atualizado e o teste de sincronia rotas↔docs continua passando.
- D-15: Testes de integração por endpoint, isolamento por cliente e estados inválidos. `bin/rails test` não roda
  localmente (banco de teste de outro usuário): verificar por inspeção/ruby -c/rubocop/brakeman; suíte vale no CI.

### Claude's Discretion
Nomes de serviços/helpers, formato exato das mensagens, forma do lote de seleção de grupos, onde centralizar a regra
"edição volta para pending".
</decisions>

<canonical_refs>
- app/controllers/api/v1/ai/{artes,divulgacoes,clients}_controller.rb, base_controller.rb
- app/controllers/admin/artes_controller.rb (update/check_editable/mark_revised), admin/whatsapp_groups_controller.rb
- app/models/{arte,approval_response,whatsapp_group,whatsapp_instance}.rb, app/services/whatsapp/*
- docs/api-ia.md; fase 33 CONTEXT (upload) e fase 32 (divulgações)
</canonical_refs>
