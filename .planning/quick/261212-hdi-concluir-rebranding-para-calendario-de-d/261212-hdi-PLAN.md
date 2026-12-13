---
phase: quick/261212-hdi-concluir-rebranding-para-calendario-de-d
plan: 1
type: execute
wave: 1
depends_on: []
files_modified:
  - .env.example
  - config/environments/production.rb
  - deploy/Caddyfile
  - docker-compose.yml
  - config/database.yml
  - config/storage.yml
  - config/deploy.yml
  - Dockerfile
  - README.md
  - db/seeds.rb
  - app/models/whatsapp_instance.rb
  - app/services/evolution.rb
  - test/models/whatsapp_instance_test.rb
  - test/services/evolution/instance_provisioner_test.rb
  - test/services/evolution/client_test.rb
  - test/controllers/webhooks/evolution_controller_test.rb
  - test/controllers/admin/clients_controller_test.rb
  - test/controllers/admin/whatsapp_instances_controller_test.rb
  - test/controllers/admin/whatsapp_groups_controller_test.rb
  - test/controllers/admin/divulgacoes_controller_test.rb
  - test/controllers/sessions_controller_test.rb
  - test/controllers/api/v1/admin/approval_responses_controller_test.rb
  - test/controllers/api/v1/admin/base_controller_test.rb
  - test/controllers/api/v1/admin/clients_controller_test.rb
  - test/controllers/api/v1/admin/sessions_controller_test.rb
  - test/controllers/api/v1/admin/artes_controller_test.rb
  - test/controllers/api/v1/ai/clients_controller_test.rb
  - test/controllers/api/v1/client/artes_controller_test.rb
  - test/controllers/api/v1/client/approval_responses_controller_test.rb
  - test/controllers/client/home_controller_test.rb
autonomous: true
requirements: []

estimate:
  tokens: 75000
  raw_tokens: 75000
  tasks: 3
  confidence: low

must_haves:
  truths:
    - "Nenhum arquivo versionado contém mais o host público antigo hardcoded: o host vem de APP_HOST (lista separada por vírgula; o 1º é o host dos links de e-mail), com fallback para o host da 1ª origin de CORS_ORIGINS (já obrigatória em produção). Um redeploy da stack atual SEM variável nova continua aceitando o domínio em uso, e config.hosts nunca fica vazio (lista vazia desligaria o HostAuthorization)"
    - "O build da imagem (assets:precompile com SECRET_KEY_BASE_DUMMY=1, sem env de runtime) continua passando"
    - "Um redeploy sem variável nova continua usando o MESMO banco (nome/usuário legados como default de POSTGRES_DB/POSTGRES_USER), os MESMOS volumes (name: do compose intocado) e o MESMO bucket S3 (default legado de S3_BUCKET); a senha vem de CALENDARIO_DIVULGACOES_DATABASE_PASSWORD com fallback para a variável legada"
    - "bin/rails db:seed com ADMIN_EMAIL definido RENOMEIA o admin legado (mesmo id, mesma senha, mesmas sessões) em vez de criar outro; sem ADMIN_EMAIL mantém o admin legado intacto; rodar 2x não muda nada nem duplica usuário"
    - "Instâncias Evolution NOVAS recebem o prefixo divulgacoes_client_<id>; um cliente cuja linha gravada usa o nome legado do próprio id continua resolvendo para o nome gravado (Criar instância -> 403 -> adopt reaproveita a mesma sessão pareada), e o X-Webhook-Secret já configurado no Evolution continua validando (HMAC sobre o nome gravado, fórmula inalterada)"
    - "Todo identificador legado que ficou de propósito (bancos, usuário do banco, projeto/volumes do compose, bucket, prefixo Evolution legado, e-mail legado do admin) está documentado no README com o motivo e o passo de migração; as pendências de decisão externa estão no SUMMARY"
  artifacts:
    - path: config/environments/production.rb
      provides: "resolução de APP_HOST -> config.hosts + action_mailer.default_url_options"
    - path: deploy/Caddyfile
      provides: "site address via placeholder de ambiente APP_HOST"
    - path: config/database.yml
      provides: "nomes/usuário de produção via ENV com default legado + senha com fallback legado"
    - path: config/storage.yml
      provides: "bucket via S3_BUCKET com default legado"
    - path: db/seeds.rb
      provides: "seed idempotente que renomeia o admin legado"
    - path: app/models/whatsapp_instance.rb
      provides: "INSTANCE_NAME_PREFIX, LEGACY_INSTANCE_NAME_PREFIX, legacy_evolution_name_for, evolution_name_for com precedência do nome legado gravado"
    - path: README.md
      provides: "seção Rebranding — identificadores legados e migração"
  key_links:
    - from: docker-compose.yml
      to: config/environments/production.rb
      via: "ENV APP_HOST nos serviços web e jobs -> config.hosts e action_mailer.default_url_options (jobs entrega e-mails via deliver_later)"
    - from: docker-compose.yml
      to: config/database.yml
      via: "POSTGRES_DB / POSTGRES_USER (default legado) e CALENDARIO_DIVULGACOES_DATABASE_PASSWORD"
    - from: app/services/evolution/instance_provisioner.rb
      to: app/models/whatsapp_instance.rb
      via: "#call -> WhatsappInstance.evolution_name_for(@client) -> webhook_secret_for(name) -> create_instance / adopt"
    - from: app/controllers/webhooks/evolution_controller.rb
      to: app/models/whatsapp_instance.rb
      via: "webhook_secret_for(params[:instance]) — HMAC sobre o nome gravado, sem mudança de fórmula"
    - from: db/seeds.rb
      to: app/models/user.rb
      via: "update!(email_address:) no registro legado — normalizes :email_address, id/password_digest/sessions preservados"
---

<objective>
Concluir o rebranding para "Calendário de Divulgações" nos pontos que ainda carregam a
marca antiga, SEM quebrar produção (banco, volumes, bucket, sessões do WhatsApp já
pareadas, webhooks assinados e o login do admin).

Já feito no working tree e NÃO deve ser refeito (apenas commitado no início da Task 1):
views/layouts/títulos, `public/logo.svg` (rename já staged), manifest PWA, módulo
`CalendarioDivulgacoes` em `config/application.rb`, migration
`db/migrate/20261212120000_rename_default_agency_name.rb` + `db/schema.rb`, cabeçalho do
`docker-compose.yml`.

Falta (este plano):
1. Domínio público -> placeholder explícito configurável via `APP_HOST` (Task 1, tracer).
2. Identificadores `calendario_livia*` -> configuráveis via ENV com default legado, renomes
   só onde é seguro, migração documentada (Task 2).
3. E-mail do admin (seed idempotente que renomeia) + prefixo de instância Evolution novo
   com compatibilidade para nomes já gravados (Task 3).

Princípio que rege as três tasks: decisões externas (domínio novo/DNS, e-mail novo do
admin, nome real do banco em produção) viram placeholder/ENV com default que preserva o
comportamento atual, e entram como pendência no SUMMARY.

Restrições do ambiente: `bin/rails test` NÃO roda aqui (banco de teste pertence a outro
usuário do SO — limitação de ambiente, não defeito). Verificação por inspeção, `ruby -c`,
`git grep`, `docker compose config` e `bin/rails runner` (produção com
`SECRET_KEY_BASE_DUMMY=1`, sem banco; desenvolvimento dentro de transação com rollback).
Os testes novos/alterados rodam no CI (`.github/workflows/ci.yml` já define
`EVOLUTION_WEBHOOK_*`). NUNCA commitar `.planning/state.json`, nada de `public/assets/`,
nem `.planning/phases/32-divulga-es-na-api-de-ia/.gitkeep`; usar `git add <caminho>`
explícito, nunca `git add -A`/`git add .`. NUNCA ler `.env` (segredos) — os comandos de
verificação usam `--env-file /dev/null` / `env -u` justamente para não depender dele.

Output: os arquivos de `files_modified`, commits `chore|feat|test(quick-261212-hdi): ...`
e `261212-hdi-SUMMARY.md` com a lista de pendências.
</objective>

<execution_context>
@~/.claude/gsd-core/workflows/execute-plan.md
@~/.claude/gsd-core/templates/summary.md
</execution_context>

<context>
@.planning/STATE.md
@config/environments/production.rb
@config/application.rb
@deploy/Caddyfile
@docker-compose.yml
@.env.example
@config/database.yml
@config/storage.yml
@config/deploy.yml
@README.md
@db/seeds.rb
@app/models/user.rb
@app/models/whatsapp_instance.rb
@app/services/evolution/instance_provisioner.rb
@app/controllers/admin/whatsapp_instances_controller.rb
@app/controllers/webhooks/evolution_controller.rb
@test/models/whatsapp_instance_test.rb
@test/services/evolution/instance_provisioner_test.rb
</context>

<tasks>

<!-- planner-discipline-allow: livia -->
<!-- planner-discipline-allow: ilhacriativa -->
<!-- planner-discipline-allow: CALENDARIO_LIVIA_DATABASE_PASSWORD -->

<task type="tracer">
  <name>Task 1: Commitar o rebranding já feito + host público via APP_HOST de ponta a ponta (.env.example -> compose -> production.rb -> Caddyfile)</name>
  <files>.env.example, docker-compose.yml, config/environments/production.rb, deploy/Caddyfile</files>
  <action>
PASSO 0 — commit do trabalho pré-existente (antes de qualquer edição nova). Rode `git status --porcelain` e confirme que o working tree tem exatamente o rebranding já feito: os 10 arquivos em `app/assets` e `app/views` modificados, `config/application.rb`, `db/schema.rb`, `docker-compose.yml` (só a linha do cabeçalho), o rename staged `public/logo-livia.svg -> public/logo.svg` e o untracked `db/migrate/20261212120000_rename_default_agency_name.rb`. Faça `git add` desses caminhos explicitamente (inclua `public/logo-livia.svg` e `public/logo.svg` para o rename), confira com `git diff --cached --name-only` que NÃO entrou `.planning/state.json`, nada de `public/assets/` nem o `.gitkeep` da fase 32, e commite como `chore(quick-261212-hdi): rebranding visual para Calendário de Divulgações (views, logo, manifest, módulo, agency_name default)`. Não altere o conteúdo desses arquivos.

PASSO 1 — `config/environments/production.rb`. No início do bloco `Rails.application.configure do` (antes da linha de `config.action_mailer.default_url_options`, que hoje vem antes de `config.hosts`), calcule uma variável local `app_hosts` assim: (a) `ENV["APP_HOST"]` dividido por vírgula, com strip, descartando vazios (o compose passa string vazia quando a variável não existe); (b) se vazio, o host (`URI.parse(...).host`) da primeira entrada de `ENV["CORS_ORIGINS"]` (dividida por vírgula, com strip), resgatando `URI::InvalidURIError` como nil — CORS_ORIGINS já é obrigatória em produção (`config/application.rb` levanta KeyError sem ela), então um redeploy sem APP_HOST continua servindo o domínio atual; (c) se ainda vazio e `ENV["SECRET_KEY_BASE_DUMMY"]` presente (build da imagem/`assets:precompile`, mesmo padrão de exceção de `config/application.rb` e `config/initializers/evolution.rb`), use o placeholder inócuo `build.invalid`; (d) senão, `raise` com mensagem em pt-BR dizendo para definir APP_HOST (ex.: `calendario.SEU-DOMINIO.com.br`) ou CORS_ORIGINS com a origin pública. A lista NUNCA pode terminar vazia: `config.hosts` vazio desliga o HostAuthorization (vira allow-all). Troque o host literal de `config.action_mailer.default_url_options` por `app_hosts.first` (protocol continua `https`) e `config.hosts = app_hosts`. Atualize os comentários dessas duas linhas (mantendo a referência fase 25 / D-09) para explicar APP_HOST, o fallback e que, durante uma troca de domínio, APP_HOST pode listar o novo e o antigo. Não toque em `config.host_authorization` (exclusão do /up).

PASSO 2 — `docker-compose.yml`. No cabeçalho, troque o exemplo da linha de CORS_ORIGINS por `https://calendario.SEU-DOMINIO.com.br` e adicione em "Opcionais" a linha `APP_HOST` explicando: host(s) público(s) aceito(s) pelo Rails, separados por vírgula; default = host do CORS_ORIGINS. Nos blocos `environment` de `web` E de `jobs` adicione `APP_HOST: ${APP_HOST:-}` (jobs também precisa: e-mails com link saem via deliver_later no worker), com um comentário curto apontando para `config/environments/production.rb`. Não mexa em `name:`, volumes nem nas variáveis de banco nesta task (Task 2 cuida).

PASSO 3 — `.env.example`. Adicione um bloco `APP_HOST=calendario.SEU-DOMINIO.com.br` com comentário (opcional; lista separada por vírgula; o 1º vira o host dos links de e-mail; sem ele o Rails usa o host do CORS_ORIGINS; numa troca de domínio liste novo e antigo até o antigo sair). Troque o valor de `CORS_ORIGINS` e de `EVOLUTION_WEBHOOK_BASE_URL` por `https://calendario.SEU-DOMINIO.com.br`. Acima de `EVOLUTION_WEBHOOK_BASE_URL` acrescente uma nota: cada instância Evolution guarda a URL de webhook do momento em que foi criada/adotada — ao trocar o domínio, mantenha o domínio antigo respondendo (proxy + APP_HOST) até reapontar os webhooks das instâncias existentes.

PASSO 4 — `deploy/Caddyfile`. Troque o site address literal por `{$APP_HOST}` (placeholder de ambiente do Caddy, sem default — um default levaria o Caddy a pedir certificado para um domínio inexistente) e reescreva o comentário do topo para dizer que o host vem da variável APP_HOST (um único host, ex.: `calendario.SEU-DOMINIO.com.br`), que é o mesmo valor validado por `config.hosts`, e que este arquivo é opcional (a stack atual usa nginx-proxy-manager na frente do `web`). Remova toda menção ao host antigo. Não altere o bloco comentado do MinIO.

Commit: `feat(quick-261212-hdi): host público configurável via APP_HOST (placeholder no lugar do domínio antigo)`.
  </action>
  <verify>
    <automated>git ls-files --error-unmatch public/logo.svg db/migrate/20261212120000_rename_default_agency_name.rb >/dev/null && ! git ls-files --error-unmatch .planning/state.json >/dev/null 2>&1 && test -z "$(git ls-files public/assets)" && { git grep -q -i 'ilhacriativa\.autopyweb' -- . ':!.planning'; test $? -eq 1; } && test "$(grep -cF '{$APP_HOST}' deploy/Caddyfile)" -ge 1 && test "$(grep -c 'SEU-DOMINIO' .env.example)" -ge 3 && docker compose --env-file /dev/null -f docker-compose.yml config --quiet && cfg="$(env APP_HOST=novo.example.com docker compose --env-file /dev/null -f docker-compose.yml config --format json 2>/dev/null)" && CFG="$cfg" ruby -rjson -e 'c = JSON.parse(ENV["CFG"]); %w[web jobs].each { |s| v = c.dig("services", s, "environment", "APP_HOST"); abort("#{s} APP_HOST=#{v.inspect}") unless v == "novo.example.com" }; puts "OK-COMPOSE-APP_HOST"' && env SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production APP_HOST='novo.example.com, antigo.example.com' CORS_ORIGINS=https://cors.example.com bin/rails runner 'h = Rails.application.config.hosts; m = Rails.application.config.action_mailer.default_url_options; abort("hosts=#{h.inspect}") unless h == ["novo.example.com", "antigo.example.com"]; abort("mailer=#{m.inspect}") unless m[:host] == "novo.example.com" && m[:protocol] == "https"; puts "OK-APP_HOST"' && env -u APP_HOST SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production CORS_ORIGINS=https://cors.example.com bin/rails runner 'h = Rails.application.config.hosts; abort("fallback=#{h.inspect}") unless h == ["cors.example.com"]; puts "OK-FALLBACK"' && env -u APP_HOST -u CORS_ORIGINS SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production bin/rails runner 'abort("hosts vazio no build") if Rails.application.config.hosts.empty?; puts "OK-BUILD"'</automated>
  </verify>
  <done>
- Commit `chore(quick-261212-hdi)` contém só o rebranding pré-existente (logo, migration e schema rastreados; `.planning/state.json` e `public/assets/` continuam fora do git).
- Baselines dos gates: domínio antigo em arquivos versionados [HEAD=7 linhas EXPECT==0, gate = `git grep -q` com status 1]; `{$APP_HOST}` no Caddyfile [HEAD=0 EXPECT>=1]; `SEU-DOMINIO` no .env.example [HEAD=0 EXPECT>=3]; compose renderizado em JSON tem `APP_HOST` == `novo.example.com` em `web` e `jobs` [HEAD=ausente nos dois].
- Boot de produção (runner com SECRET_KEY_BASE_DUMMY, sem banco): APP_HOST com 2 hosts vira `config.hosts` == os 2 e mailer usa o 1º; sem APP_HOST cai no host do CORS_ORIGINS; sem nenhum dos dois (build) não fica vazio e não levanta.
- `docker compose --env-file /dev/null config --quiet` sai 0.
  </done>
</task>

<task type="auto">
  <name>Task 2: Identificadores calendario_livia — ENV com default legado onde renomear quebraria produção, renome onde é seguro, migração documentada</name>
  <files>config/database.yml, config/storage.yml, docker-compose.yml, .env.example, config/deploy.yml, Dockerfile, README.md</files>
  <action>
Regra desta task: nada que identifique dado persistido em produção muda de valor efetivo. Bancos, usuário do banco, volumes e bucket ficam com o nome legado como DEFAULT e passam a ser configuráveis via ENV; renomes de fato só onde não há dado (comentários, Kamal não usado).

`config/database.yml`:
- `development` e `test`: mantenha os nomes físicos atuais. Acima de `development:` adicione comentário: nomes legados mantidos de propósito — renomear faria o Rails procurar um banco que não existe na máquina local; ver README, seção Rebranding.
- `production`: imediatamente antes de `production:`, defina com uma tag ERB `<% %>` uma variável local com o nome base do banco = `ENV["POSTGRES_DB"].presence` ou, se ausente, o nome legado atual da base primária de produção. Use-a em `primary.database` e, com os sufixos `_cache`, `_queue`, `_cable`, nos três bancos auxiliares (hoje eles já seguem exatamente esse padrão — o default reproduz os nomes atuais). `primary.username` = `ENV["POSTGRES_USER"].presence` ou o usuário legado atual. `primary.password` = `ENV["CALENDARIO_DIVULGACOES_DATABASE_PASSWORD"].presence` ou, como fallback, a variável legada `CALENDARIO_LIVIA_DATABASE_PASSWORD` (comentário: legado aceito para deploys que ainda só definem a antiga; remover quando nenhum deploy depender dela). Comentário no bloco explicando que POSTGRES_DB/POSTGRES_USER do container postgres só valem no initdb (volume vazio): em volume existente, mudar o valor NÃO renomeia o banco.

`config/storage.yml`: `bucket:` passa a ser `ENV["S3_BUCKET"].presence` ou o nome atual (prefixo legado + `Rails.env`). Comentário: o default é o bucket onde estão os blobs já enviados; trocar sem copiar os objetos quebra todas as imagens existentes.

`docker-compose.yml`:
- Mantenha `name: calendario-livia` EXATAMENTE como está e adicione comentário acima: NÃO renomear — o nome do projeto prefixa os volumes (`postgres_data`, `storage`); trocar cria volumes novos vazios e o app sobe sem o banco/arquivos de produção. Migração no README.
- Serviço `db`: `POSTGRES_DB: ${POSTGRES_DB:-<nome legado atual>}`, `POSTGRES_USER: ${POSTGRES_USER:-<usuário legado atual>}` e no healthcheck `pg_isready -U ${POSTGRES_USER:-<usuário legado atual>}` (substituição do compose, mesmo default).
- Serviços `web` e `jobs`: `POSTGRES_USER` com o mesmo default; ADICIONE `POSTGRES_DB` com o mesmo default (o Rails de produção agora lê); renomeie a chave da senha para `CALENDARIO_DIVULGACOES_DATABASE_PASSWORD: ${POSTGRES_PASSWORD}` (a variável do Portainer continua sendo POSTGRES_PASSWORD — nada muda para quem opera); ADICIONE `S3_BUCKET: ${S3_BUCKET:-}` no bloco de object storage.
- Cabeçalho "Opcionais": acrescente POSTGRES_DB, POSTGRES_USER e S3_BUCKET com "(default = nome legado — ver README, Rebranding)".

`.env.example`: acrescente um bloco comentado (linhas iniciando com `#`) para `POSTGRES_DB`, `POSTGRES_USER` e `S3_BUCKET` dizendo que são opcionais e que o default é o nome legado (ver README). NÃO escreva os nomes legados neste arquivo.

`config/deploy.yml` (Kamal — esqueleto gerado pelo Rails, IP placeholder, NÃO é o caminho de deploy ativo; o ativo é docker-compose via Portainer): troque `service`, `image`, o comentário `...-db` e o volume `..._storage` para `calendario_divulgacoes` e adicione no topo um comentário dizendo que o Kamal não é o caminho de deploy em uso.

`Dockerfile`: troque os nomes nos comentários de exemplo (`docker build -t` / `--name`) para `calendario_divulgacoes`. Só comentários.

`README.md`: troque o título genérico por `# Calendário de Divulgações`. Na linha que cita a base de desenvolvimento, acrescente "(nome físico legado — ver Rebranding)". Adicione a seção `## Rebranding — identificadores legados e migração` com uma tabela (identificador | onde | por que ficou | como migrar) cobrindo: domínio público (APP_HOST / CORS_ORIGINS / EVOLUTION_WEBHOOK_BASE_URL, DNS e proxy; listar novo+antigo em APP_HOST durante a transição; webhooks das instâncias existentes continuam no domínio antigo até serem reapontados); bancos de produção (4 bases e usuário; migrar = app parado, `ALTER DATABASE ... RENAME TO ...` nas 4 bases e/ou `ALTER ROLE ... RENAME TO ...`, depois definir POSTGRES_DB/POSTGRES_USER no Portainer; lembrar que renomear role com senha MD5 exige redefinir a senha); variável de senha (nova CALENDARIO_DIVULGACOES_DATABASE_PASSWORD, legado aceito); projeto/volumes do compose (não renomear `name:`; migrar = criar volume novo e copiar com um container descartável montando os dois, depois declarar os volumes como `external` com `name:` explícito); bucket S3 (migrar = espelhar os objetos com `mc mirror` e definir S3_BUCKET); bancos de dev/test. Deixe ao final da seção um parágrafo-âncora curto que a Task 3 completará com "Admin" e "Instâncias Evolution".

Commit: `feat(quick-261212-hdi): nomes de banco/bucket via ENV com default legado, Kamal/Dockerfile renomeados, migração documentada`.
  </action>
  <verify>
    <automated>legacy_files="$(git grep -l -e calendario_livia -e calendario-livia -e CALENDARIO_LIVIA -- . ':!.planning')" && test "$(printf '%s\n' "$legacy_files" | LC_ALL=C sort | tr '\n' ' ')" = "README.md config/database.yml config/storage.yml docker-compose.yml " && git grep -q '^service: calendario_divulgacoes$' -- config/deploy.yml && docker compose --env-file /dev/null -f docker-compose.yml config --quiet && cfg="$(env -u POSTGRES_DB -u POSTGRES_USER docker compose --env-file /dev/null -f docker-compose.yml config --format json 2>/dev/null)" && CFG="$cfg" ruby -rjson -e 'c = JSON.parse(ENV["CFG"]); abort("name=#{c["name"]}") unless c["name"] == "calendario-livia"; %w[db web jobs].each { |s| e = c.dig("services", s, "environment"); abort("#{s} POSTGRES_USER=#{e["POSTGRES_USER"]}") unless e["POSTGRES_USER"] == "calendario_livia"; abort("#{s} POSTGRES_DB=#{e["POSTGRES_DB"]}") unless e["POSTGRES_DB"] == "calendario_livia_production" }; abort("healthcheck") unless c.dig("services", "db", "healthcheck", "test").join(" ").include?("pg_isready -U calendario_livia"); %w[web jobs].each { |s| e = c.dig("services", s, "environment"); abort("#{s}: chave de senha legada ainda no compose") if e.key?("CALENDARIO_LIVIA_DATABASE_PASSWORD"); abort("#{s}: chave de senha nova ausente") unless e.key?("CALENDARIO_DIVULGACOES_DATABASE_PASSWORD"); abort("#{s}: S3_BUCKET ausente") unless e.key?("S3_BUCKET") }; puts "OK-COMPOSE-LEGADO"' && cfg2="$(env POSTGRES_DB=novo_db docker compose --env-file /dev/null -f docker-compose.yml config --format json 2>/dev/null)" && CFG="$cfg2" ruby -rjson -e 'c = JSON.parse(ENV["CFG"]); %w[db web jobs].each { |s| v = c.dig("services", s, "environment", "POSTGRES_DB"); abort("#{s} POSTGRES_DB=#{v}") unless v == "novo_db" }; puts "OK-COMPOSE-ENV"' && env -u POSTGRES_DB -u POSTGRES_USER -u CALENDARIO_DIVULGACOES_DATABASE_PASSWORD SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production CORS_ORIGINS=https://cors.example.com CALENDARIO_LIVIA_DATABASE_PASSWORD=senha-legada bin/rails runner 'c = ActiveRecord::Base.configurations.configs_for(env_name: "production").map { |x| [x.name, x.database, x.configuration_hash[:username], x.configuration_hash[:password]] }; e = [["primary", ""], ["cache", "_cache"], ["queue", "_queue"], ["cable", "_cable"]].map { |n, s| [n, "calendario_livia_production#{s}", "calendario_livia", "senha-legada"] }; abort(c.map { |r| r[0..2] }.inspect) unless c == e; puts "OK-DB-LEGADO"' && env SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production CORS_ORIGINS=https://cors.example.com POSTGRES_DB=novo_db POSTGRES_USER=novo_user CALENDARIO_DIVULGACOES_DATABASE_PASSWORD=senha-nova CALENDARIO_LIVIA_DATABASE_PASSWORD=senha-legada bin/rails runner 'c = ActiveRecord::Base.configurations.configs_for(env_name: "production").map { |x| [x.name, x.database, x.configuration_hash[:username], x.configuration_hash[:password]] }; e = [["primary", ""], ["cache", "_cache"], ["queue", "_queue"], ["cable", "_cable"]].map { |n, s| [n, "novo_db#{s}", "novo_user", "senha-nova"] }; abort(c.map { |r| r[0..2] }.inspect) unless c == e; puts "OK-DB-ENV"' && bin/rails runner 'd = ActiveRecord::Base.connection_db_config.database; abort(d) unless d == "calendario_livia_development"; b = -> { YAML.safe_load(ERB.new(File.read(Rails.root.join("config/storage.yml"))).result, aliases: true)["amazon"]["bucket"] }; ENV.delete("S3_BUCKET"); abort("bucket default=#{b.call}") unless b.call == "calendario-livia-development"; ENV["S3_BUCKET"] = "bucket-novo"; abort("bucket env=#{b.call}") unless b.call == "bucket-novo"; puts "OK-DEV-DB-BUCKET"'</automated>
  </verify>
  <done>
- Arquivos versionados com identificador legado [HEAD="Dockerfile README.md config/database.yml config/deploy.yml config/storage.yml docker-compose.yml" EXPECT=="README.md config/database.yml config/storage.yml docker-compose.yml"] — os 4 restantes só como default/fallback/documentação.
- Compose renderizado em JSON sem variáveis: `name` == calendario-livia [HEAD=igual — preservação]; POSTGRES_USER legado em db+web+jobs [HEAD=igual nos 3 — preservação]; POSTGRES_DB legado em db+web+jobs [HEAD=só no db]; healthcheck `pg_isready -U` legado [HEAD=igual — preservação]; web e jobs com a chave de senha nova, sem a legada, e com S3_BUCKET [HEAD=só a legada, sem S3_BUCKET]; com POSTGRES_DB=novo_db os 3 serviços recebem novo_db [HEAD=só o db].
- Runner de produção: sem ENV -> 4 bancos/usuário legados e senha do fallback legado; com ENV -> novo_db(+sufixos)/novo_user/senha nova (a nova vence a legada).
- Runner de dev: banco de desenvolvimento inalterado; bucket default = legado, S3_BUCKET sobrescreve.
- README tem a seção Rebranding com a tabela de migração.
  </done>
</task>

<task type="auto">
  <name>Task 3: Admin — seed idempotente que renomeia o e-mail legado; Evolution — prefixo novo para instâncias novas, nome legado gravado continua valendo</name>
  <files>db/seeds.rb, app/models/whatsapp_instance.rb, app/services/evolution.rb, README.md, test/models/whatsapp_instance_test.rb, test/services/evolution/instance_provisioner_test.rb, test/services/evolution/client_test.rb, test/controllers/webhooks/evolution_controller_test.rb, test/controllers/admin/clients_controller_test.rb, test/controllers/admin/whatsapp_instances_controller_test.rb, test/controllers/admin/whatsapp_groups_controller_test.rb, test/controllers/admin/divulgacoes_controller_test.rb, test/controllers/sessions_controller_test.rb, test/controllers/api/v1/admin/approval_responses_controller_test.rb, test/controllers/api/v1/admin/base_controller_test.rb, test/controllers/api/v1/admin/clients_controller_test.rb, test/controllers/api/v1/admin/sessions_controller_test.rb, test/controllers/api/v1/admin/artes_controller_test.rb, test/controllers/api/v1/ai/clients_controller_test.rb, test/controllers/api/v1/client/artes_controller_test.rb, test/controllers/api/v1/client/approval_responses_controller_test.rb, test/controllers/client/home_controller_test.rb</files>
  <precondition>O banco de desenvolvimento responde a `bin/rails runner` e contém o usuário admin legado (`admin@ilhacriativa.com.br`) — checado em 2026-12-12; os probes do verify rodam dentro de transação com rollback e não alteram o banco.</precondition>
  <action>
PARTE A — `db/seeds.rb` (preservar o login do admin existente). Reescreva usando VARIÁVEIS LOCAIS (não constantes: o arquivo é carregado via `load` e uma constante redefinida gera warning a cada execução): e-mail legado = `admin@ilhacriativa.com.br`; e-mail alvo = `ENV["ADMIN_EMAIL"]` com strip/downcase, nil se vazio; placeholder de criação = `admin@calendario-divulgacoes.example` (TLD reservado .example — explicitamente um placeholder). Lógica: (1) se existe usuário com o e-mail legado: se há alvo, o alvo é diferente do legado e nenhum usuário já usa o alvo -> `update!(email_address: alvo)` no MESMO registro (id, password_digest e sessions intactos — nunca tocar na senha aqui) e `puts` informando a renomeação; se não há alvo -> não faz nada e `puts` avisando que o admin legado foi mantido e que basta definir ADMIN_EMAIL para renomear; se o alvo já pertence a outro usuário -> não renomeia e `puts` avisando o conflito. (2) Se NÃO existe usuário legado -> `User.find_or_create_by!(email_address: alvo || placeholder)` com o bloco de senha atual (ADMIN_PASSWORD com o fallback que já existe) — esse caminho é o de banco novo e o de re-execução depois do rename (encontra o renomeado e não cria nada). Mantenha o comentário SECURITY sobre ADMIN_PASSWORD e o `puts` final. Resultado: rodar 2x com o mesmo ADMIN_EMAIL é no-op; nunca cria um segundo admin quando o legado existe.

PARTE B — `app/models/whatsapp_instance.rb`. Adicione as constantes `INSTANCE_NAME_PREFIX = "divulgacoes_client_"` e `LEGACY_INSTANCE_NAME_PREFIX = "livia_client_"` (comentário: o legado NÃO pode ser removido enquanto existir linha gravada ou instância no manager com esse prefixo). Adicione `self.legacy_evolution_name_for(client)` = prefixo legado + `client.id`. Reescreva `self.evolution_name_for(client)`: se existe linha `where(client_id: client.id, instance_name: legacy_evolution_name_for(client))` (qualquer connection_state, inclusive :unpaired deixado por #unlink) devolve o nome legado; senão devolve `INSTANCE_NAME_PREFIX` + `client.id`. Match EXATO por client_id + nome (T-26-07 — nunca por prefixo parcial: a linha de um cliente que reutilizou a conexão legada de OUTRO cliente não faz este cliente herdar aquele nome). Atualize o comentário do método: deixa de ser "sem I/O" (uma consulta indexada por client_id); explique que é por isso que os 3 chamadores (`InstanceProvisioner#call`, `shareable_targets` e o guard de `Admin::WhatsappInstancesController#reuse`) continuam corretos sem mudança — cliente com linha legada mantém Criar -> 403 -> adopt sobre a mesma sessão pareada e continua sem ver a própria conexão no select de reuso; e que `webhook_secret_for` é HMAC do nome GRAVADO, então o X-Webhook-Secret já configurado no Evolution continua batendo. NÃO altere `webhook_secret_for`, `shareable_targets`, o provisioner nem o controller.

PARTE C — `app/services/evolution.rb`: no comentário de `READ_TIMEOUT_GROUPS`, troque o nome de instância citado por "uma instância real de produção (64 grupos)". Só comentário.

PARTE D — testes (mecânico + novos).
- Em todos os arquivos de `test/` que contêm o prefixo legado, substitua `livia_client_` por `divulgacoes_client_`: guarde a lista de `git grep -l 'livia_client_' -- test` numa variável (se vier vazia, pare e investigue) e rode `sed -i 's/livia_client_/divulgacoes_client_/g'` sobre esses arquivos. Os nomes nesses testes são arbitrários (stubs/paths consistentes entre si) — a substituição global preserva cada asserção; o único que afirma o formato determinístico é `evolution_name_for is deterministic per client id`, que passa a esperar o prefixo novo (correto).
- Em todos os arquivos de `test/` com o domínio de e-mail legado, substitua `@ilhacriativa.com.br` por `@calendario-divulgacoes.example` (mesma técnica: lista de `git grep -l` numa variável, depois `sed -i`). Os testes criam seus próprios usuários via `find_or_create_by!`, nenhum depende do seed.
- Em `test/controllers/client/home_controller_test.rb`, troque o nome de cliente de teste que usa o nome da marca antiga por `Cliente Teste Home` (nenhuma asserção usa esse texto).
- Em `test/models/whatsapp_instance_test.rb`, adicione (usando as constantes/`legacy_evolution_name_for`, nunca o literal legado): (1) cliente com linha :unpaired gravada sob `legacy_evolution_name_for(@client)` -> `evolution_name_for` devolve o nome legado; (2) cliente B cuja linha grava o nome legado de @client (conexão reutilizada) -> `evolution_name_for(B)` devolve `INSTANCE_NAME_PREFIX` + B.id; (3) `webhook_secret_for(nome legado)` == `OpenSSL::HMAC.hexdigest("SHA256", Evolution.webhook_hmac_key, nome legado)` (contrato do header já configurado no Evolution); (4) `shareable_targets` lista a entrada conectada com o nome legado de @client quando @client NÃO tem linha legada (instância órfã reaproveitável pelo select) e a exclui quando @client tem a linha legada — siga o padrão de stub de `Evolution::Client.stub(:fetch_instances, ...)` do teste "shareable_targets lista entrada Evolution conectada com irma local...".
- Em `test/services/evolution/instance_provisioner_test.rb`, adicione dois testes de `#call` seguindo o padrão `Evolution::Client.stub(:create_instance, ->(**kw) { ... })` de `test/controllers/admin/whatsapp_instances_controller_test.rb` (resposta fake com `instance.instanceId`, `hash` e `qrcode.base64`), capturando `kw[:instance_name]`: cliente sem linha -> cria com `INSTANCE_NAME_PREFIX` + id; cliente com linha :unpaired legada -> `create_instance` recebe o nome legado e a linha persistida mantém esse nome.

PARTE E — `README.md`: complete a seção Rebranding (parágrafo-âncora da Task 2) com duas linhas na tabela: "Admin" (e-mail legado mantido até definir ADMIN_EMAIL e rodar `bin/rails db:seed` no container web — o seed renomeia o mesmo usuário, senha inalterada; avisar o admin do novo login) e "Instâncias Evolution" (novas usam o prefixo novo; linhas gravadas com o prefixo legado continuam pelo nome gravado; não renomear instâncias no manager — o nome é a chave do HMAC do webhook e do roteamento).

Lembrete: não rode `bin/rails test` esperando sucesso (limitação de permissão do ambiente); valide com o verify abaixo e deixe os testes para o CI. Commits sugeridos: `feat(quick-261212-hdi): seed renomeia o admin legado e prefixo Evolution novo com compatibilidade` e `test(quick-261212-hdi): prefixo/e-mail novos nos testes + cobertura do nome legado`.
  </action>
  <verify>
    <automated>for f in db/seeds.rb app/models/whatsapp_instance.rb app/services/evolution.rb test/models/whatsapp_instance_test.rb test/services/evolution/instance_provisioner_test.rb test/controllers/client/home_controller_test.rb; do ruby -c "$f" >/dev/null || exit 1; done && { git grep -q -i 'livia' -- test; test $? -eq 1; } && { git grep -q 'ilhacriativa' -- test; test $? -eq 1; } && test "$(git grep -l 'livia_client' -- app)" = "app/models/whatsapp_instance.rb" && git grep -q 'LEGACY_INSTANCE_NAME_PREFIX = "livia_client_"' -- app/models/whatsapp_instance.rb && git grep -q 'INSTANCE_NAME_PREFIX = "divulgacoes_client_"' -- app/models/whatsapp_instance.rb && test "$(git grep -l 'ilhacriativa\.com\.br' -- . ':!.planning')" = "db/seeds.rb" && bin/rails runner 'ActiveRecord::Base.transaction do; legacy = User.find_by!(email_address: "admin@ilhacriativa.com.br"); n = User.count; digest = legacy.password_digest; seeds = Rails.root.join("db/seeds.rb").to_s; ENV.delete("ADMIN_EMAIL"); load seeds; abort("sem ADMIN_EMAIL renomeou ou criou") unless legacy.reload.email_address == "admin@ilhacriativa.com.br" && User.count == n; ENV["ADMIN_EMAIL"] = " Novo.Admin@calendario-divulgacoes.example "; 2.times { load seeds }; legacy.reload; abort("rename falhou: #{legacy.email_address} count=#{User.count}") unless legacy.email_address == "novo.admin@calendario-divulgacoes.example" && legacy.password_digest == digest && User.count == n; puts "OK-SEED"; raise ActiveRecord::Rollback; end' && bin/rails runner 'ActiveRecord::Base.transaction do; c = Client.create!(name: "Probe rebranding hdi", password: "senha1234", password_confirmation: "senha1234"); novo = "divulgacoes_client_#{c.id}"; legado = WhatsappInstance.legacy_evolution_name_for(c); abort("novo=#{WhatsappInstance.evolution_name_for(c)}") unless WhatsappInstance.evolution_name_for(c) == novo && legado != novo; o = Client.create!(name: "Probe rebranding hdi B", password: "senha1234", password_confirmation: "senha1234"); o.create_whatsapp_instance!(instance_name: legado, connection_state: :connected); abort("vazou legado de outro cliente") unless WhatsappInstance.evolution_name_for(c) == novo; c.create_whatsapp_instance!(instance_name: legado, connection_state: :unpaired); abort("legado gravado nao resolveu") unless WhatsappInstance.evolution_name_for(c) == legado; puts "OK-EVO"; raise ActiveRecord::Rollback; end'</automated>
  </verify>
  <done>
- Gates: `livia` (case-insensitive) em test/ [HEAD=63 linhas EXPECT==0]; `ilhacriativa` em test/ [HEAD=13 linhas EXPECT==0]; `livia_client` em app/ [HEAD=2 arquivos (model + comentário em evolution.rb) EXPECT==só app/models/whatsapp_instance.rb, na constante legada]; constantes `INSTANCE_NAME_PREFIX`/`LEGACY_INSTANCE_NAME_PREFIX` [HEAD=ausentes]; e-mail legado no repo [HEAD=14 arquivos EXPECT==só db/seeds.rb].
- Probe do seed (dev, rollback): sem ADMIN_EMAIL não renomeia nem cria; com ADMIN_EMAIL (com espaço/maiúsculas) renomeia o MESMO usuário para o e-mail normalizado, senha idêntica, contagem de usuários inalterada mesmo rodando 2x.
- Probe Evolution (dev, rollback): cliente novo -> prefixo novo; linha de OUTRO cliente com o nome legado não vaza; linha legada do próprio cliente -> nome legado.
- Testes novos escritos (4 no model, 2 no provisioner); `ruby -c` limpo; execução fica para o CI.
- README com as linhas "Admin" e "Instâncias Evolution" na seção Rebranding.
  </done>
</task>

</tasks>

<threat_model>
## Trust Boundaries

| Boundary | Description |
|----------|-------------|
| internet -> proxy -> Rails (HostAuthorization) | Header Host vem do cliente; a allow-list agora é montada a partir de ENV (APP_HOST / CORS_ORIGINS) do operador |
| Evolution manager -> POST /webhooks/evolution | Evolution chama o app com `params[:instance]` + `X-Webhook-Secret` (HMAC do nome gravado) |
| operador -> `bin/rails db:seed` | Seed altera a identidade (e-mail) da conta admin a partir de ADMIN_EMAIL |
| app -> Postgres / MinIO | Nomes de banco, usuário e bucket passam a vir de ENV com default legado |

## STRIDE Threat Register

| Threat ID | Category | Component | Severity | Disposition | Mitigation Plan |
|-----------|----------|-----------|----------|-------------|-----------------|
| T-hdi-01 | Spoofing | `config.hosts` em `config/environments/production.rb` | high | mitigate | Lista nunca vazia: APP_HOST -> host de CORS_ORIGINS -> placeholder só no build (SECRET_KEY_BASE_DUMMY) -> `raise`. Lista vazia transformaria o HostAuthorization em allow-all (DNS rebinding / Host header injection nos links de reset de senha); o runner do verify da Task 1 prova os 3 caminhos |
| T-hdi-02 | Elevation of Privilege | `db/seeds.rb` | medium | mitigate | Só renomeia o registro com o e-mail legado EXATO para um ADMIN_EMAIL explícito; nunca cria um segundo admin quando o legado existe; recusa se o alvo já pertence a outro usuário; nunca altera password_digest; sem ADMIN_EMAIL é no-op |
| T-hdi-03 | Spoofing | `Webhooks::EvolutionController` / `webhook_secret_for` | high | mitigate | Fórmula do HMAC e chave inalteradas; o segredo continua derivado do nome GRAVADO (legado ou novo) + chave global, então o prefixo não enfraquece a assinatura e instâncias legadas continuam validando; teste novo fixa o contrato |
| T-hdi-04 | Information Disclosure | `WhatsappInstance.evolution_name_for` | medium | mitigate | Resolução legada só por match EXATO `client_id` + nome legado do próprio id (T-26-07); probe e teste provam que a linha de outro cliente com o nome legado não faz este cliente herdar aquela sessão |
| T-hdi-05 | Denial of Service | banco / volumes / bucket de produção | high | mitigate | Defaults = nomes legados atuais em database.yml, compose e storage.yml; `name:` do compose intocado; gates de preservação no verify da Task 2; migração só documentada |
| T-hdi-06 | Denial of Service | boot de produção sem APP_HOST | medium | mitigate | Fallback para o host de CORS_ORIGINS (já obrigatória) — redeploy da stack atual sem variável nova não entra em crash-loop |
| T-hdi-07 | Information Disclosure | comandos de verificação | low | mitigate | Verify usa `--env-file /dev/null` / `env -u` e nunca imprime valores de senha (mensagens de abort cortam a coluna de senha); `.env` nunca é lido |
| T-hdi-08 | Tampering | `.env.example` / Caddyfile | low | accept | Só placeholders (`calendario.SEU-DOMINIO.com.br`), nenhum segredo; Caddyfile sem default evita ACME para domínio inexistente |
| T-hdi-SC | Tampering | npm/pip/cargo installs | low | accept | Nenhuma instalação de pacote nesta task — Package Legitimacy Gate não se aplica |
</threat_model>

<verification>
- Os 3 `<automated>` das tasks saem 0, rodados da raiz do repo (cada um é autocontido).
- `git log --oneline -5` mostra os commits `chore|feat|test(quick-261212-hdi)`; `git status --porcelain` continua listando como untracked apenas `.planning/state.json`, `public/assets/` e o `.gitkeep` da fase 32 (mais os artefatos `.planning/quick/261212-hdi-*`, que o orquestrador commita).
- Inspeção de `git diff HEAD~N -- config/database.yml docker-compose.yml config/storage.yml`: todo valor legado restante aparece apenas como default (`:-`), fallback (`.presence ||`) ou `name:` do compose com comentário de NÃO renomear.
- `bin/rails test` NÃO é critério local (permissão do banco de teste); o CI roda a suíte.
</verification>

<success_criteria>
- Domínio antigo: 0 ocorrências em arquivos versionados; host público vem de APP_HOST com fallback seguro e lista nunca vazia.
- Produção não quebra num redeploy sem variável nova: mesmo banco, usuário, volumes, bucket e host aceito.
- Admin: seed idempotente renomeia o mesmo usuário quando ADMIN_EMAIL é definido; senão mantém o legado.
- Evolution: novas instâncias com `divulgacoes_client_<id>`; nomes legados gravados continuam resolvendo e assinando webhooks.
- README documenta cada identificador legado mantido + migração; o SUMMARY lista as pendências externas:
  1. Definir o domínio novo + DNS + proxy (nginx-proxy-manager) e setar APP_HOST / CORS_ORIGINS / EVOLUTION_WEBHOOK_BASE_URL no Portainer; manter o domínio antigo em APP_HOST e no proxy até reapontar os webhooks das instâncias existentes.
  2. Definir o e-mail novo do admin, rodar `ADMIN_EMAIL=... bin/rails db:seed` no container web e avisar o admin do novo login (senha inalterada).
  3. Confirmar o nome real do banco/usuário em produção (defaults legados preservados); migração opcional no README.
  4. Volumes/projeto do compose e bucket S3 mantidos; migração opcional no README.
  5. Migration `20261212120000` roda no próximo deploy (db:prepare do entrypoint do `web`).
  6. Testes novos/alterados não executados localmente — validar no CI.
</success_criteria>

<output>
Create `.planning/quick/261212-hdi-concluir-rebranding-para-calendario-de-d/261212-hdi-SUMMARY.md` when done
</output>
