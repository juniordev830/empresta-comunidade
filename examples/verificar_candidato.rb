# frozen_string_literal: true

require "tmpdir"
require "date"
require_relative "../lib/empresta_comunidade/gestao"

Gestao = EmprestaComunidade::Gestao
dia = Date.new(2026, 12, 24)
Dir.mktmpdir do |dir|
  source = File.join(dir, "estado.json")
  copy = File.join(dir, "backup.json")
  gestao = Gestao.new(hoje: -> { dia })
  gestao.cadastrar_participante("p", "Pessoa fictícia")
  gestao.cadastrar_item("i", "Item fictício")
  gestao.emprestar("i", "p")
  gestao.salvar(source)
  Gestao.criar_backup(source, copy)
  restored = Gestao.carregar(copy, hoje: -> { dia + 20 })
  raise "recuperação incompleta" unless restored.snapshot == gestao.snapshot && restored.atrasados.size == 1
  carga = restored.resumo_categorias(data: dia + 20)
  esperado = [{"categoria" => "outro", "itens" => 1, "livres" => 0,
               "aguardando_retirada" => 0, "emprestados" => 1,
               "atrasados" => 1, "reservas" => 0}]
  raise "resumo de categoria incorreto" unless carga == esperado
  movimentos = restored.resumo_movimentacoes(de: dia, ate: dia + 20)
  raise "movimentações incorretas" unless movimentos == [
    {"data" => dia.iso8601, "emprestimos" => 1, "renovacoes" => 0, "devolucoes" => 0}
  ]
  raise "renovações incorretas" unless restored.resumo_renovacoes(data: dia + 20).fetch("vencidos") == 1
  restored.devolver("i")
  raise "origem alterada" unless File.binread(source) == File.binread(copy) && restored.emprestimos_ativos.empty?

  puts "Consumidor: empréstimo, resumo por categoria, atraso, backup, restauração e devolução OK"
  [100, 1000, 3000].each do |n|
    sample = Gestao.new
    n.times do |i|
      sample.cadastrar_participante("p#{i}", "Pessoa fictícia")
      sample.cadastrar_item("i#{i}", "Item fictício")
      sample.emprestar("i#{i}", "p#{i}", data: dia)
    end
    times = []
    6.times do |i|
      dest = File.join(dir, "backup-#{n}-#{i}.json")
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      sample.salvar(source)
      loaded = Gestao.carregar(source)
      Gestao.criar_backup(source, dest)
      elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
      raise "snapshot incompleto" unless loaded.emprestimos_ativos.size == n && File.binread(source) == File.binread(dest)
      times << elapsed unless i.zero?
    end
    puts format("%d empréstimos, %d bytes: mediana %.2f ms (5 amostras)", n, File.size(source), times.sort[2])
  end
end
