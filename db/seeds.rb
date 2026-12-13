# Admin user seed — idempotente e seguro para producao.
# SECURITY: Em produção, use ENV.fetch("ADMIN_PASSWORD") em vez da senha hardcoded abaixo.
#
# Rebranding: o admin legado (e-mail do dominio antigo) NAO e recriado — com ADMIN_EMAIL definido
# o MESMO registro e renomeado (id, password_digest e sessions intactos; a senha nunca e tocada
# aqui). Sem ADMIN_EMAIL o admin legado fica como esta. So um banco novo (sem o legado) cria
# um admin, com ADMIN_EMAIL ou, na falta dele, um e-mail placeholder (.example = TLD reservado).
# Variaveis locais (e nao constantes): este arquivo e carregado via `load` e uma constante
# redefinida geraria warning a cada execucao.
legacy_admin_email = "admin@ilhacriativa.com.br"
target_admin_email = ENV["ADMIN_EMAIL"].to_s.strip.downcase.presence
placeholder_admin_email = "admin@calendario-divulgacoes.example"

legacy_admin = User.find_by(email_address: legacy_admin_email)

if legacy_admin
  if target_admin_email.nil?
    puts "Admin legado (#{legacy_admin_email}) mantido. Defina ADMIN_EMAIL e rode `bin/rails db:seed` para renomeá-lo."
  elsif target_admin_email == legacy_admin_email
    puts "ADMIN_EMAIL igual ao e-mail do admin legado; nada a renomear."
  elsif User.exists?(email_address: target_admin_email)
    puts "ADMIN_EMAIL (#{target_admin_email}) já pertence a outro usuário; admin legado NÃO renomeado."
  else
    legacy_admin.update!(email_address: target_admin_email)
    puts "Admin legado renomeado para #{target_admin_email} (mesmo usuário e mesma senha)."
  end
else
  User.find_or_create_by!(email_address: target_admin_email || placeholder_admin_email) do |u|
    u.password = ENV.fetch("ADMIN_PASSWORD", "SenhaSegura123!")
    u.password_confirmation = ENV.fetch("ADMIN_PASSWORD", "SenhaSegura123!")
  end
end

puts "Seed concluído: #{User.count} admin(s) criado(s)."
