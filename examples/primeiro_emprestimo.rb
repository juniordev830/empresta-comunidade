require "date"
require "tmpdir"
require_relative "../lib/empresta_comunidade/gestao"

gestao = EmprestaComunidade::Gestao.new
gestao.cadastrar_participante("ana", "Ana", contato: "ana@example.test")
gestao.cadastrar_participante("bia", "Bia")
gestao.cadastrar_item("furadeira", "Furadeira", categoria: "ferramenta")

gestao.emprestar("furadeira", "ana", dias: 7, data: Date.new(2026, 11, 8))
gestao.reservar("furadeira", "bia")
puts "Atrasos antes da devolução: #{gestao.atrasados(data: Date.new(2026, 11, 16)).size}"
gestao.devolver("furadeira", data: Date.new(2026, 11, 16))
gestao.emprestar("furadeira", "bia", dias: 14, data: Date.new(2026, 11, 16))

puts gestao.exportar_csv
Dir.mktmpdir("empresta-exemplo-") do |dir|
  caminho = File.join(dir, "estado.json")
  gestao.salvar(caminho)
  restaurado = EmprestaComunidade::Gestao.carregar(caminho)
  puts "Empréstimos ativos após restaurar: #{restaurado.estatisticas.fetch("emprestados")}"
end
