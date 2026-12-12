class Admin::WhatsappGroupsController < Admin::BaseController
  before_action :set_client, :set_instance
  before_action :set_group, only: [ :show ]

  # Lê SOMENTE o cache local (whatsapp_groups) — este arquivo nunca fala com o
  # host WhatsApp externo (GRUPO-02/SC2).
  def index
    return if @instance.nil?

    @pagy, @active_groups = pagy(
      @instance.whatsapp_groups.where(active: true)
               .order(Arel.sql("subject ASC NULLS LAST")).order(:remote_jid),
      limit: 25
    )
    @inactive_groups = @instance.whatsapp_groups.where(active: false)
                                 .order(Arel.sql("subject ASC NULLS LAST")).order(:remote_jid)
  end

  # Dispara Whatsapp::SyncGroupsJob em background (GRUPO-01). Todo o guard
  # (instância conectada, gate de irmãs, cache de 15s, estado syncing) vive em
  # Whatsapp::GroupSyncRequest, o mesmo serviço do endpoint da IA (fase 34, D-11);
  # aqui só se traduz o resultado para o flash.
  def sync
    case Whatsapp::GroupSyncRequest.call(@instance)
    when :not_connected
      redirect_to admin_client_whatsapp_groups_path(@client),
                  alert: "A instância está desconectada. Reconecte o número antes de sincronizar os grupos."
    when :already_syncing
      redirect_to admin_client_whatsapp_groups_path(@client), notice: "Sincronização já em andamento."
    when :enqueue_failed
      redirect_to admin_client_whatsapp_groups_path(@client),
                  alert: "Não foi possível iniciar a sincronização. Tente de novo em instantes."
    else
      redirect_to admin_client_whatsapp_groups_path(@client),
                  notice: "Sincronização iniciada. Os grupos aparecem aqui em instantes."
    end
  end

  # Fase 34 (D-12): grava a escolha de divulgação dos grupos DA PÁGINA pelo mesmo serviço da API
  # (Whatsapp::GroupSelection, escopado na instância do cliente da URL, tudo ou nada).
  #
  # WR-04 (34-REVIEW): só o que o admin MUDOU é gravado. O form manda o estado completo da página
  # (page_group_ids[] + selected_group_ids[]) e também quem estava escolhido quando a página foi
  # renderizada (originally_selected_ids[]); marcados agora = marcados - originais, desmarcados agora
  # = originais - marcados. Assim um grupo que a IA desmarcou depois de a página abrir, e que o admin
  # nem tocou, NÃO volta a ser elegível para envios reais só porque o checkbox velho ainda vinha
  # marcado. Id fora da página é ignorado; id de outro cliente/inativo/inexistente -> nada é gravado.
  def update_selection
    if @instance.nil?
      return redirect_to admin_client_whatsapp_groups_path(@client), alert: "Este cliente ainda não tem um número pareado."
    end

    permitted = params.permit(:page, page_group_ids: [], selected_group_ids: [], originally_selected_ids: [])
    page_ids  = numeric_ids(permitted[:page_group_ids])
    marked    = numeric_ids(permitted[:selected_group_ids])
    return redirect_to(admin_client_whatsapp_groups_path(@client), alert: "Nenhum grupo para salvar.") if page_ids.empty?

    page = permitted[:page].to_s.match?(/\A\d+\z/) ? permitted[:page] : nil
    # Sem o estado original não há como saber o que o admin mudou (aba aberta antes desta versão, ou
    # POST montado à mão): recusa em vez de adivinhar e regravar a página inteira.
    unless params.key?(:originally_selected_ids)
      return redirect_to admin_client_whatsapp_groups_path(@client, page: page),
                         alert: "A página de grupos está desatualizada. Recarregue e salve de novo."
    end

    originally  = numeric_ids(permitted[:originally_selected_ids])
    changed_on  = (marked - originally) & page_ids
    changed_off = (originally - marked) & page_ids
    if changed_on.empty? && changed_off.empty?
      return redirect_to admin_client_whatsapp_groups_path(@client, page: page), notice: "Nenhuma alteração para salvar."
    end

    Whatsapp::GroupSelection.new(@instance).apply(selected_ids: changed_on, unselected_ids: changed_off)
    redirect_to admin_client_whatsapp_groups_path(@client, page: page),
                notice: "Seleção de grupos salva. Só os grupos marcados aparecem para agendar divulgações."
  rescue ActiveRecord::RecordNotFound
    redirect_to admin_client_whatsapp_groups_path(@client), alert: "Grupo não encontrado."
  end

  # Prova canônica do isolamento cross-client da fase (GRUPO-03/SC5): o único
  # dado renderizado vem de @group, resolvido em set_group SEMPRE a partir de
  # @client.whatsapp_instance.whatsapp_groups -- nunca WhatsappGroup.find cru.
  def show
  end

  # Único backing de sync_status: as 3 colunas de estado local, nunca o
  # Evolution nem introspecção do solid_queue (Pattern 5). Payload restrito a
  # 4 chaves -- sem nomes de grupo, sem JIDs, sem contagem de inativos
  # (RESEARCH Security V13, T-27-03). Já escopado por params[:client_id] via
  # set_client.
  def sync_status
    render json: {
      syncing: @instance&.groups_sync_syncing? || false,
      synced_at: @instance&.groups_synced_at&.iso8601,
      error: @instance&.groups_sync_error,
      count: @instance ? @instance.whatsapp_groups.where(active: true).count : 0
    }
  end

  private

  # Só ids inteiros (descarta lixo, escalares no lugar da lista e Hash).
  def numeric_ids(values)
    Array(values).map(&:to_s).grep(/\A\d+\z/).map(&:to_i).uniq
  end

  def set_client   = @client = Client.find(params[:client_id])
  def set_instance = @instance = @client.whatsapp_instance

  # Toda leitura de grupo único parte de @client.whatsapp_instance.whatsapp_groups
  # -- nunca WhatsappGroup.find/.where (GRUPO-03/SC5: cross-client id ->
  # RecordNotFound -> redirect genérico, sem vazar subject/remote_jid de outro
  # cliente). @instance nil (cliente sem instância) degrada para o MESMO
  # RecordNotFound -- nunca um NoMethodError em `.whatsapp_groups` de uma
  # associação ausente.
  def set_group
    raise ActiveRecord::RecordNotFound if @instance.nil?

    @group = @instance.whatsapp_groups.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to admin_client_whatsapp_groups_path(@client), alert: "Grupo não encontrado."
  end
end
