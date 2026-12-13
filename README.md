# Calendário de Divulgações

This README would normally document whatever steps are necessary to get the
application up and running.

Things you may want to cover:

* Ruby version

* System dependencies

* Configuration

* Database creation

* Database initialization

* How to run the test suite

* Services (job queues, cache servers, search engines, etc.)

* Deployment instructions

* ...

## Background jobs in development

Development usa o adapter `solid_queue` para o Active Job (`config.active_job.queue_adapter = :solid_queue`
em `config/environments/development.rb`). Isso torna jobs agendados (`set(wait:)` / `set(wait_until:)`)
duráveis — eles sobrevivem a um restart do `bin/dev`, ao contrário do adapter `:async` (in-process).

- As tabelas `solid_queue_*` vivem na base **`calendario_livia_development`** (nome físico legado — ver Rebranding; dev tem uma base única;
  `config.solid_queue.connects_to` é production-only).
- Rode `bin/setup` uma vez para carregá-las. O passo é idempotente; se preferir rodar à mão:
  `bin/rails runner "load Rails.root.join('db/queue_schema.rb') unless ActiveRecord::Base.connection.table_exists?(:solid_queue_jobs)"`
- `bin/dev` sobe o processo `jobs` (`bin/jobs`, linha `jobs:` no `Procfile.dev`) junto de `web` e `css`.

## Rebranding — identificadores legados e migração

O produto passou a se chamar "Calendário de Divulgações". Tudo que é só texto/visual já foi renomeado.
Os identificadores abaixo **continuam com o nome antigo de propósito**: eles apontam para dado persistido
em produção (banco, volumes, bucket, sessões do WhatsApp) e renomeá-los sem migrar o dado deixaria o app
subindo vazio. Cada um é configurável por ENV (ou fica fixo) com **default = nome legado**, então um redeploy
sem variável nova continua usando exatamente o mesmo banco, volumes e bucket.

| Identificador | Onde | Por que ficou | Como migrar |
|---|---|---|---|
| Domínio público | `APP_HOST`, `CORS_ORIGINS`, `EVOLUTION_WEBHOOK_BASE_URL` (Portainer); DNS e proxy (nginx-proxy-manager) | O domínio novo depende de decisão externa (DNS/proxy). Sem `APP_HOST`, o Rails usa o host de `CORS_ORIGINS` | Criar o DNS e o host no proxy; definir as três variáveis. Durante a transição, liste **novo e antigo** em `APP_HOST` (o 1º é o host dos links de e-mail) e mantenha o domínio antigo no proxy: as instâncias Evolution existentes guardam a URL de webhook de quando foram criadas e continuam chamando o domínio antigo até serem reapontadas |
| Bancos e usuário de produção | `config/database.yml`, `docker-compose.yml` (`POSTGRES_DB`, `POSTGRES_USER`) | São 4 bases (primária + `_cache`, `_queue`, `_cable`) e um usuário já existentes no volume do Postgres. `POSTGRES_DB`/`POSTGRES_USER` do container só valem no `initdb` (volume vazio): mudar a variável num volume existente **não** renomeia nada e o app não acharia o banco | Com o app parado: `ALTER DATABASE <antigo> RENAME TO <novo>;` nas 4 bases e/ou `ALTER ROLE <antigo> RENAME TO <novo>;` (renomear role zera a senha MD5 — redefina com `ALTER ROLE <novo> PASSWORD '...'`). Depois defina `POSTGRES_DB`/`POSTGRES_USER` no Portainer (`POSTGRES_DB` é o nome da base primária; as outras são derivadas pelos sufixos) |
| Variável de senha do banco | `CALENDARIO_DIVULGACOES_DATABASE_PASSWORD` (nova) / `CALENDARIO_LIVIA_DATABASE_PASSWORD` (legada) | O compose passa a injetar a nova a partir de `POSTGRES_PASSWORD` (nada muda para quem opera). A legada continua aceita como fallback para deploys que só definem a antiga | Definir a nova e remover a legada quando nenhum deploy depender dela |
| Projeto e volumes do compose | `name:` em `docker-compose.yml` (volumes `postgres_data`, `storage`) | O nome do projeto prefixa os volumes. Trocar o `name:` cria volumes novos e vazios | **Não** renomear `name:`. Para migrar: criar o volume novo e copiar com um container descartável montando os dois (`docker run --rm -v antigo:/from -v novo:/to alpine cp -a /from/. /to/`), depois declarar os volumes como `external: true` com `name:` explícito |
| Bucket S3/MinIO | `config/storage.yml` (`S3_BUCKET`) | O default é o bucket onde estão os blobs já enviados; trocar sem copiar os objetos quebra todas as imagens existentes | Espelhar os objetos (`mc mirror origem/bucket-antigo destino/bucket-novo`), conferir, e só então definir `S3_BUCKET` |
| Bancos de dev/test | `config/database.yml` | Renomear faria o Rails procurar um banco que não existe na máquina local | Opcional: `ALTER DATABASE ... RENAME` local e ajustar o `database.yml` |
| Admin | `db/seeds.rb` | O e-mail do admin legado (domínio antigo) é o login em uso; trocá-lo é decisão externa. Sem `ADMIN_EMAIL`, o seed mantém o admin legado intacto | Definir `ADMIN_EMAIL` e rodar `bin/rails db:seed` no container `web`: o seed **renomeia o mesmo usuário** (mesmo id, senha e sessões inalteradas; rodar 2x não duplica). Avisar o admin do novo login |
| Instâncias Evolution | `WhatsappInstance::INSTANCE_NAME_PREFIX` / `LEGACY_INSTANCE_NAME_PREFIX` | Instâncias novas usam o prefixo `divulgacoes_client_<id>`; linhas já gravadas com o prefixo legado continuam resolvendo pelo **nome gravado** (sessão pareada, Criar -> 403 -> adopt e `X-Webhook-Secret` seguem válidos). O nome é a chave do HMAC do webhook e do roteamento | **Não** renomear instâncias no manager do Evolution. Para abandonar o prefixo legado seria preciso recriar/reparear a instância do cliente |

Observação: o Kamal (`config/deploy.yml`) não é o caminho de deploy em uso — só o esqueleto gerado pelo Rails; o deploy ativo é o `docker-compose.yml` via Portainer.
