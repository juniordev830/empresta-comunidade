# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../lib/empresta_comunidade/gestao"

class GestaoTest < Minitest::Test
  DIA = Date.new(2026, 11, 8)

  def setup
    @gestao = EmprestaComunidade::Gestao.new(hoje: -> { DIA })
    @gestao.cadastrar_participante("ana", " Ana Silva ", contato: "ana@example.test")
    @gestao.cadastrar_participante("bia", "Bia")
    @gestao.cadastrar_participante("caio", "Caio")
    @gestao.cadastrar_item("furadeira", " Furadeira ", categoria: "ferramenta", descricao: "Sem fio")
    @gestao.cadastrar_item("livro", "Livro Ruby", categoria: "livro")
    @gestao.cadastrar_item("camera", "Câmera", categoria: "equipamento")
    @gestao.cadastrar_item("kit", "Kit", categoria: "outro")
  end

  def test_resumo_renovacoes_counts_exclusive_current_obstacles
    @gestao.emprestar("furadeira", "ana", dias: 1, data: DIA)
    @gestao.emprestar("livro", "bia", dias: 5, data: DIA)
    @gestao.reservar("livro", "caio")
    @gestao.emprestar("camera", "caio", dias: 7, data: DIA)
    @gestao.renovar("camera", "caio", data: DIA)
    @gestao.renovar("camera", "caio", data: DIA + 1)
    @gestao.emprestar("kit", "ana", dias: 10, data: DIA + 3)
    antes = @gestao.snapshot
    esperado = {"total"=>4, "elegiveis"=>0, "vencidos"=>1, "limite"=>1,
                "com_reservas"=>1, "retirada_futura"=>1}
    assert_equal esperado, @gestao.resumo_renovacoes(data: DIA + 2)
    assert_equal 1, @gestao.resumo_renovacoes(data: DIA + 3).fetch("elegiveis")
    # A data de vencimento ainda permite renovar.
    assert_equal 1, @gestao.resumo_renovacoes(data: DIA + 1).fetch("elegiveis")
    assert_raises(ArgumentError) { @gestao.resumo_renovacoes(data: DIA.iso8601) }
    assert_equal antes, @gestao.snapshot
    vazio = EmprestaComunidade::Gestao.new.resumo_renovacoes(data: DIA)
    assert_equal [0], vazio.values.uniq
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restaurado = EmprestaComunidade::Gestao.carregar(path)
      assert_equal esperado, restaurado.resumo_renovacoes(data: DIA + 2)
      assert_equal original, File.binread(path)
    end
  end

  def test_resumo_movimentacoes_counts_dated_events_without_exposing_ids
    @gestao.emprestar("furadeira", "ana", dias: 3, data: DIA - 1)
    @gestao.renovar("furadeira", "ana", dias: 2, data: DIA)
    @gestao.devolver("furadeira", data: DIA + 1)
    @gestao.emprestar("livro", "bia", dias: 4, data: DIA + 1)
    @gestao.reservar("livro", "caio")
    antes = @gestao.snapshot
    esperado = [
      {"data"=>DIA.iso8601, "emprestimos"=>0, "renovacoes"=>1, "devolucoes"=>0},
      {"data"=>(DIA + 1).iso8601, "emprestimos"=>1, "renovacoes"=>0, "devolucoes"=>1}
    ]
    resultado = @gestao.resumo_movimentacoes(de: DIA, ate: DIA + 1)
    assert_equal esperado, resultado
    resultado.first.fetch("data").replace("alterada")
    assert_equal esperado, @gestao.resumo_movimentacoes(de: DIA, ate: DIA + 1)
    assert_empty @gestao.resumo_movimentacoes(de: DIA + 2, ate: DIA + 2)
    assert_raises(ArgumentError) { @gestao.resumo_movimentacoes(de: DIA + 1, ate: DIA) }
    assert_raises(ArgumentError) { @gestao.resumo_movimentacoes(de: DIA.iso8601, ate: DIA) }
    assert_equal antes, @gestao.snapshot
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restaurado = EmprestaComunidade::Gestao.carregar(path)
      assert_equal esperado, restaurado.resumo_movimentacoes(de: DIA, ate: DIA + 1)
      assert_equal original, File.binread(path)
    end
  end

  def test_category_summary_distinguishes_waiting_pickups_from_free_items
    @gestao.emprestar("furadeira", "ana", dias: 1, data: DIA)
    @gestao.reservar("furadeira", "bia")
    @gestao.emprestar("livro", "bia", dias: 2, data: DIA)
    @gestao.reservar("livro", "caio")
    @gestao.devolver("livro", data: DIA + 1)
    antes = @gestao.snapshot
    esperado = [
      {"categoria"=>"equipamento", "itens"=>1, "livres"=>1, "aguardando_retirada"=>0, "emprestados"=>0, "atrasados"=>0, "reservas"=>0},
      {"categoria"=>"ferramenta", "itens"=>1, "livres"=>0, "aguardando_retirada"=>0, "emprestados"=>1, "atrasados"=>1, "reservas"=>1},
      {"categoria"=>"livro", "itens"=>1, "livres"=>0, "aguardando_retirada"=>1, "emprestados"=>0, "atrasados"=>0, "reservas"=>1},
      {"categoria"=>"outro", "itens"=>1, "livres"=>1, "aguardando_retirada"=>0, "emprestados"=>0, "atrasados"=>0, "reservas"=>0}
    ]
    resultado = @gestao.resumo_categorias(data: DIA + 2)
    assert_equal esperado, resultado
    resultado.first.fetch("categoria").replace("alterado")
    assert_equal esperado, @gestao.resumo_categorias(data: DIA + 2)
    assert_equal 0, @gestao.resumo_categorias(data: DIA + 1)[1].fetch("atrasados")
    assert_raises(ArgumentError) { @gestao.resumo_categorias(data: DIA.iso8601) }
    assert_equal antes, @gestao.snapshot
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restored = EmprestaComunidade::Gestao.carregar(path)
      assert_equal esperado, restored.resumo_categorias(data: DIA + 2)
      assert_equal original, File.binread(path)
    end
  end

  def test_category_summary_empty_catalog
    assert_empty EmprestaComunidade::Gestao.new.resumo_categorias(data: DIA)
  end

  def test_summarizes_due_loans_without_identifiers_or_changes
    @gestao.emprestar("furadeira", "ana", dias: 1, data: DIA)
    @gestao.emprestar("livro", "bia", dias: 1, data: DIA)
    @gestao.emprestar("camera", "caio", dias: 2, data: DIA)
    @gestao.emprestar("kit", "ana", dias: 2, data: DIA)
    @gestao.devolver("kit", data: DIA + 1)
    antes = @gestao.snapshot
    esperado = [
      { "prazo" => (DIA + 1).iso8601, "quantidade" => 2 },
      { "prazo" => (DIA + 2).iso8601, "quantidade" => 1 }
    ]

    resultado = @gestao.resumo_vencimentos(de: DIA + 1, ate: DIA + 2)
    assert_equal esperado, resultado
    resultado.first.fetch("prazo").replace("alterado")
    assert_equal esperado, @gestao.resumo_vencimentos(de: DIA + 1, ate: DIA + 2)
    assert_empty @gestao.resumo_vencimentos(de: DIA + 3, ate: DIA + 3)
    assert_raises(ArgumentError) { @gestao.resumo_vencimentos(de: DIA + 2, ate: DIA + 1) }
    assert_raises(ArgumentError) { @gestao.resumo_vencimentos(de: DIA.iso8601, ate: DIA) }
    assert_equal antes, @gestao.snapshot
  end

  def test_filters_history_by_inclusive_period_without_changing_order
    @gestao.emprestar("furadeira", "ana", dias: 2, data: DIA - 1)
    @gestao.emprestar("livro", "bia", dias: 2, data: DIA)
    @gestao.devolver("furadeira", data: DIA)
    @gestao.devolver("livro", data: DIA + 1)
    antes = @gestao.snapshot

    assert_equal %w[emprestado devolvido], @gestao.historico(de: DIA, ate: DIA).map { |e| e.fetch("tipo") }
    assert_equal ["furadeira"], @gestao.historico(tipo: "devolvido", de: DIA, ate: DIA).map { |e| e.fetch("item_id") }
    assert_equal 3, @gestao.historico(de: DIA).size
    assert_equal 1, @gestao.historico(ate: DIA - 1).size
    assert_raises(ArgumentError) { @gestao.historico(de: DIA + 1, ate: DIA) }
    assert_raises(ArgumentError) { @gestao.historico(de: DIA.iso8601) }
    assert_equal antes, @gestao.snapshot
  end

  def test_lists_active_loans_due_in_inclusive_window_without_mutation
    @gestao.emprestar("furadeira", "ana", dias: 2, data: DIA - 3)
    @gestao.emprestar("livro", "bia", dias: 2, data: DIA - 2)
    @gestao.emprestar("camera", "caio", dias: 2, data: DIA)
    @gestao.emprestar("kit", "ana", dias: 2, data: DIA + 1)
    antes = @gestao.snapshot

    assert_equal %w[livro camera], @gestao.vencendo(de: DIA, ate: DIA + 2).map { |e| e.fetch("item_id") }
    assert_equal ["livro"], @gestao.vencendo(de: DIA, ate: DIA).map { |e| e.fetch("item_id") }
    assert_empty @gestao.vencendo(de: DIA + 4, ate: DIA + 5)
    assert_raises(ArgumentError) { @gestao.vencendo(de: DIA + 1, ate: DIA) }
    assert_raises(ArgumentError) { @gestao.vencendo(de: DIA.iso8601, ate: DIA) }
    @gestao.vencendo(de: DIA, ate: DIA).first["prazo"].replace("2026-01-01")
    assert_equal antes, @gestao.snapshot

    @gestao.devolver("livro", data: DIA)
    assert_empty @gestao.vencendo(de: DIA, ate: DIA)
  end

  def test_summarizes_overdue_active_loans_by_due_date_without_identifiers
    @gestao.emprestar("furadeira", "ana", dias: 1, data: DIA - 3)
    @gestao.emprestar("livro", "bia", dias: 2, data: DIA - 4)
    @gestao.emprestar("camera", "caio", dias: 1, data: DIA - 2)
    @gestao.emprestar("kit", "ana", dias: 1, data: DIA - 1)
    antes = @gestao.snapshot

    esperado = [
      { "prazo" => (DIA - 2).iso8601, "dias_atraso" => 2, "quantidade" => 2 },
      { "prazo" => (DIA - 1).iso8601, "dias_atraso" => 1, "quantidade" => 1 }
    ]
    assert_equal esperado, @gestao.resumo_atrasos
    assert_empty @gestao.resumo_atrasos(data: DIA - 2)
    assert_raises(ArgumentError) { @gestao.resumo_atrasos(data: DIA.iso8601) }
    @gestao.resumo_atrasos.first.fetch("prazo").replace("alterado")
    assert_equal esperado, @gestao.resumo_atrasos
    assert_equal antes, @gestao.snapshot

    @gestao.devolver("furadeira", data: DIA)
    assert_equal 1, @gestao.resumo_atrasos.first.fetch("quantidade")
  end

  def test_registers_participants_with_normalized_fields
    ana = @gestao.participantes.find { |p| p["id"] == "ana" }
    assert_equal "Ana Silva", ana["nome"]
    assert_equal "ana@example.test", ana["contato"]
    assert_equal %w[ana bia caio], @gestao.participantes.map { |p| p["id"] }
  end

  def test_rejects_duplicate_participant_without_changing_state
    before = @gestao.participantes
    assert_raises(ArgumentError) { @gestao.cadastrar_participante("ana", "Outra Ana") }
    assert_equal before, @gestao.participantes
  end

  def test_invalid_text_does_not_poison_domain_or_backup
    antes = @gestao.snapshot
    [+"Texto \xC3", "Texto \xFF".b].each do |invalido|
      assert_raises(ArgumentError) { @gestao.cadastrar_participante("novo", invalido) }
      assert_raises(ArgumentError) { @gestao.cadastrar_participante("novo", "Nome", contato: invalido) }
      assert_raises(ArgumentError) { @gestao.cadastrar_item("novo", "Nome", descricao: invalido) }
      assert_equal antes, @gestao.snapshot
    end

    nome = "Câmera portátil"
    @gestao.cadastrar_item("novo", nome.encode(Encoding::ISO_8859_1), descricao: "Uso local 📷")
    Dir.mktmpdir do |pasta|
      caminho = File.join(pasta, "agenda.json")
      @gestao.salvar(caminho)
      restaurada = EmprestaComunidade::Gestao.carregar(caminho, hoje: -> { DIA })
      assert_equal @gestao.snapshot, restaurada.snapshot
      assert_equal nome, restaurada.pesquisar(termo: "camera portatil").fetch(0).fetch("nome")
    end
  end

  def test_participant_name_must_be_usable_in_legacy_loan
    before = @gestao.snapshot
    ["Nome\nFictício", "Nome\u007fFictício", "Nome\u0085Fictício"].each do |nome|
      erro = assert_raises(ArgumentError) { @gestao.cadastrar_participante("novo", nome) }
      assert_match(/nome/, erro.message)
      refute_includes erro.message, nome
      assert_equal before, @gestao.snapshot
    end

    @gestao.cadastrar_participante("novo", "João 🚲")
    @gestao.emprestar("livro", "novo", data: DIA)
    assert_equal "novo", @gestao.emprestimos_ativos.first.fetch("participante_id")
  end

  def test_backup_with_unusable_participant_name_is_rejected_without_changes
    Dir.mktmpdir do |pasta|
      caminho = File.join(pasta, "agenda.json")
      dados = @gestao.snapshot
      dados.fetch("participantes").first["nome"] = "Nome\nFictício"
      bytes = JSON.generate(dados)
      File.binwrite(caminho, bytes)
      erro = assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(caminho) }
      assert_match(/nome/, erro.message)
      refute_includes erro.message, "Fictício"
      assert_equal bytes.b, File.binread(caminho)
    end
  end

  def test_rejects_empty_ids_names_and_contacts
    ["", " ", nil, 42].each do |id|
      assert_raises(ArgumentError) { @gestao.cadastrar_participante(id, "Nome") }
    end
    assert_raises(ArgumentError) { @gestao.cadastrar_participante("novo", "") }
    assert_raises(ArgumentError) { @gestao.cadastrar_participante("novo", "Nome", contato: " ") }
  end

  def test_rejects_oversized_text_fields
    assert_raises(ArgumentError) { @gestao.cadastrar_participante("x" * 201, "Nome") }
    assert_raises(ArgumentError) { @gestao.cadastrar_item("novo", "N" * 201) }
  end

  def test_registers_items_with_categories_and_descriptions
    item = @gestao.itens.find { |i| i["id"] == "furadeira" }
    assert_equal "Furadeira", item["nome"]
    assert_equal "ferramenta", item["categoria"]
    assert_equal "Sem fio", item["descricao"]
    assert item["disponivel"]
    assert_equal 0, item["reservas"]
  end

  def test_rejects_duplicate_items_and_invalid_categories
    assert_raises(ArgumentError) { @gestao.cadastrar_item("livro", "Duplicado") }
    assert_raises(ArgumentError) { @gestao.cadastrar_item("novo", "Teste", categoria: "desconhecida") }
    assert_equal 4, @gestao.itens.length
  end

  def test_searches_by_term_category_and_availability
    assert_equal ["furadeira"], @gestao.pesquisar(termo: "SEM FIO").map { |i| i["id"] }
    assert_equal ["livro"], @gestao.pesquisar(categoria: "LIVRO").map { |i| i["id"] }
    assert_equal 4, @gestao.pesquisar(disponivel: true).length
    @gestao.emprestar("livro", "ana")
    assert_equal ["livro"], @gestao.pesquisar(disponivel: false).map { |i| i["id"] }
    assert_equal [], @gestao.pesquisar(categoria: "livro", disponivel: true)
  end

  def test_search_ignores_diacritics_without_changing_catalog_records
    @gestao.cadastrar_item("áudio-1", "Microfone", categoria: "equipamento", descricao: "Captação portátil")
    @gestao.cadastrar_item("video-1", "Câmera portátil", categoria: "equipamento")
    @gestao.emprestar("video-1", "ana")
    antes = @gestao.snapshot

    assert_equal ["video-1"], @gestao.pesquisar(termo: "CAMERA", categoria: "equipamento", disponivel: false).map { |i| i["id"] }
    assert_equal %w[camera video-1], @gestao.pesquisar(termo: "Ca\u0302mera").map { |i| i["id"] }
    assert_equal ["áudio-1"], @gestao.pesquisar(termo: "AUDIO-1").map { |i| i["id"] }
    resultado = @gestao.pesquisar(termo: "captacao portatil", disponivel: true)
    assert_equal 1, resultado.length
    assert_equal "Captação portátil", resultado.fetch(0).fetch("descricao")
    assert_empty @gestao.pesquisar(termo: "\u0302")
    assert_equal antes, @gestao.snapshot
  end

  def test_search_rejects_invalid_filters
    assert_raises(ArgumentError) { @gestao.pesquisar(categoria: "carro") }
    assert_raises(ArgumentError) { @gestao.pesquisar(disponivel: "sim") }
    assert_raises(ArgumentError) { @gestao.pesquisar(termo: 3) }
  end

  def test_explicit_invalid_category_does_not_expand_search
    antes = @gestao.snapshot
    assert_raises(ArgumentError) { @gestao.pesquisar(categoria: false) }
    assert_equal antes, @gestao.snapshot
  end

  def test_explicit_invalid_history_filters_never_expand_queries
    @gestao.emprestar("livro", "ana")
    @gestao.emprestar("camera", "bia")
    antes = @gestao.snapshot

    %i[tipo item_id participante_id].each do |campo|
      [false, 0, " ", "\u0000"].each do |valor|
        assert_raises(ArgumentError) { @gestao.historico(**{ campo => valor }) }
      end
    end
    assert_equal antes.fetch("historico"), @gestao.historico(tipo: nil, item_id: nil, participante_id: nil)
    assert_empty @gestao.historico(tipo: "desconhecido")
    assert_empty @gestao.historico(item_id: "desconhecido")
    assert_equal antes, @gestao.snapshot
  end

  def test_lending_sets_due_date_and_marks_item_unavailable
    loan = @gestao.emprestar("livro", "ana")
    assert_equal "ana", loan["participante_id"]
    assert_equal "2026-11-08", loan["retirada"]
    assert_equal "2026-11-22", loan["prazo"]
    assert_equal 0, loan["renovacoes"]
    refute @gestao.catalogo.disponivel?("livro")
  end

  def test_custom_lending_period_and_date
    loan = @gestao.emprestar("livro", "bia", dias: 30, data: DIA - 2)
    assert_equal "2026-12-06", loan["prazo"]
    assert_equal "2026-11-06", loan["retirada"]
  end

  def test_rejects_unknown_participant_and_item
    assert_raises(ArgumentError) { @gestao.emprestar("livro", "desconhecido") }
    assert_raises(ArgumentError) { @gestao.emprestar("inexistente", "ana") }
    assert @gestao.catalogo.disponivel?("livro")
  end

  def test_rejects_invalid_lending_periods_and_dates
    [0, -1, 91, 1.5, "14", nil].each do |dias|
      assert_raises(ArgumentError) { @gestao.emprestar("livro", "ana", dias: dias) }
    end
    assert_raises(ArgumentError) { @gestao.emprestar("livro", "ana", data: "2026-11-08") }
    assert @gestao.catalogo.disponivel?("livro")
  end

  def test_enforces_three_active_loans_per_participant
    %w[livro camera kit].each { |id| @gestao.emprestar(id, "ana") }
    assert_raises(ArgumentError) { @gestao.emprestar("furadeira", "ana") }
    assert_equal 3, @gestao.emprestimos_de("ana").length
    assert @gestao.catalogo.disponivel?("furadeira")
  end

  def test_prevents_duplicate_lending
    @gestao.emprestar("livro", "ana")
    assert_raises(ArgumentError) { @gestao.emprestar("livro", "bia") }
    assert_equal 1, @gestao.emprestimos_ativos.length
  end

  def test_return_restores_availability_and_records_date
    @gestao.emprestar("livro", "ana")
    devolvido = @gestao.devolver("livro", data: DIA + 3)
    assert_equal "2026-11-11", devolvido["devolucao"]
    assert @gestao.catalogo.disponivel?("livro")
    assert_empty @gestao.emprestimos_ativos
    assert_equal 1, @gestao.historico(tipo: "devolvido").length
  end

  def test_return_rejects_unknown_or_duplicate_return
    assert_raises(ArgumentError) { @gestao.devolver("livro") }
    @gestao.emprestar("livro", "ana")
    @gestao.devolver("livro")
    assert_raises(ArgumentError) { @gestao.devolver("livro") }
  end

  def test_return_rejects_date_before_checkout
    @gestao.emprestar("livro", "ana")
    assert_raises(ArgumentError) { @gestao.devolver("livro", data: DIA - 1) }
    refute @gestao.catalogo.disponivel?("livro")
  end

  def test_overdue_is_exclusive_of_due_date_and_sorted
    @gestao.emprestar("livro", "ana", dias: 2)
    @gestao.emprestar("camera", "bia", dias: 1)
    assert_empty @gestao.atrasados(data: DIA + 1)
    late = @gestao.atrasados(data: DIA + 3)
    assert_equal %w[camera livro], late.map { |loan| loan["item_id"] }
    assert_equal [2, 1], late.map { |loan| loan["dias_atraso"] }
  end

  def test_renews_loan_without_changing_original_checkout
    @gestao.emprestar("livro", "ana", dias: 5)
    renewed = @gestao.renovar("livro", "ana", dias: 7, data: DIA + 2)
    assert_equal "2026-11-20", renewed["prazo"]
    assert_equal "2026-11-08", renewed["retirada"]
    assert_equal 1, renewed["renovacoes"]
    assert_empty @gestao.atrasados(data: DIA + 10)
    assert_equal Date.new(2026, 11, 20), @gestao.catalogo.emprestimos_ativos.first.prazo
  end

  def test_renewal_rejects_wrong_borrower
    @gestao.emprestar("livro", "ana")
    assert_raises(ArgumentError) { @gestao.renovar("livro", "bia") }
    assert_equal 0, @gestao.emprestimos_ativos.first["renovacoes"]
  end

  def test_renewal_rejects_overdue_loans
    @gestao.emprestar("livro", "ana", dias: 2)
    assert_raises(ArgumentError) { @gestao.renovar("livro", "ana", data: DIA + 3) }
  end

  def test_renewal_is_limited_to_two
    @gestao.emprestar("livro", "ana")
    2.times { @gestao.renovar("livro", "ana") }
    assert_raises(ArgumentError) { @gestao.renovar("livro", "ana") }
    assert_equal 2, @gestao.emprestimos_ativos.first["renovacoes"]
  end

  def test_reservation_waitlist_is_fifo
    @gestao.emprestar("livro", "ana")
    assert_equal ["bia"], @gestao.reservar("livro", "bia")
    assert_equal %w[bia caio], @gestao.reservar("livro", "caio")
    @gestao.devolver("livro")
    assert_raises(ArgumentError) { @gestao.emprestar("livro", "caio") }
    @gestao.emprestar("livro", "bia")
    assert_equal ["caio"], @gestao.lista_espera("livro")
  end

  def test_reservation_and_cancellation_return_detached_waitlist_ids
    @gestao.emprestar("livro", "ana")
    resposta = @gestao.reservar("livro", "bia")
    resposta.first.replace("caio")
    assert_equal ["bia"], @gestao.lista_espera("livro")
    assert_equal "bia", @gestao.historico(tipo: "reservado").first.fetch("participante_id")

    @gestao.reservar("livro", "caio")
    restante = @gestao.cancelar_reserva("livro", "bia")
    restante.first.replace("bia")
    assert_equal ["caio"], @gestao.lista_espera("livro")
    assert_equal %w[bia caio], @gestao.historico(tipo: "reservado").map { |e| e.fetch("participante_id") }
  end

  def test_waitlist_lookup_and_snapshot_can_be_edited_without_reordering_saved_waitlist
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.reservar("livro", "caio")

    visao = @gestao.lista_espera("livro")
    visao.first.upcase!
    assert_equal %w[bia caio], @gestao.lista_espera("livro")

    copia = @gestao.snapshot
    copia.fetch("filas").fetch("livro").first.replace("caio")
    @gestao.devolver("livro")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal %w[bia caio], restored.lista_espera("livro")
      assert_raises(ArgumentError) { restored.emprestar("livro", "caio") }
      assert_equal "bia", restored.emprestar("livro", "bia").fetch("participante_id")
      assert_equal ["caio"], restored.lista_espera("livro")
    end
  end

  def test_waitlist_uses_the_normalized_item_id
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.reservar("livro", "caio")
    @gestao.devolver("livro")
    before = @gestao.snapshot

    assert_equal %w[bia caio], @gestao.lista_espera(" livro ")
    assert_raises(ArgumentError) { @gestao.lista_espera(" Livro ") }
    assert_equal before, @gestao.snapshot
  end

  def test_participant_loans_use_the_normalized_participant_id
    @gestao.emprestar("livro", " ana ", dias: 10)
    @gestao.emprestar("camera", "ana", dias: 2)
    before = @gestao.snapshot

    assert_equal %w[camera livro], @gestao.emprestimos_de(" ana ").map { |entry| entry.fetch("item_id") }
    assert_raises(ArgumentError) { @gestao.emprestimos_de(" Ana ") }
    assert_equal before, @gestao.snapshot
  end

  def test_cannot_reserve_available_or_own_item
    assert_raises(ArgumentError) { @gestao.reservar("livro", "bia") }
    @gestao.emprestar("livro", "ana")
    assert_raises(ArgumentError) { @gestao.reservar("livro", "ana") }
  end

  def test_prevents_duplicate_reservations
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    assert_raises(ArgumentError) { @gestao.reservar("livro", "bia") }
    assert_equal ["bia"], @gestao.lista_espera("livro")
  end

  def test_cancels_reservation_without_affecting_others
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.reservar("livro", "caio")
    assert_equal ["caio"], @gestao.cancelar_reserva("livro", "bia")
    assert_raises(ArgumentError) { @gestao.cancelar_reserva("livro", "bia") }
  end

  def test_pending_reservation_blocks_renewal
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    assert_raises(ArgumentError) { @gestao.renovar("livro", "ana") }
    assert_equal "2026-11-22", @gestao.emprestimos_ativos.first["prazo"]
  end

  def test_statistics_reflect_loans_overdue_and_reservations
    @gestao.emprestar("livro", "ana", dias: 1)
    @gestao.reservar("livro", "bia")
    stats = @gestao.estatisticas(data: DIA + 3)
    assert_equal 3, stats["participantes"]
    assert_equal 4, stats["itens"]
    assert_equal 3, stats["disponiveis"]
    assert_equal 1, stats["emprestados"]
    assert_equal 1, stats["atrasados"]
    assert_equal 1, stats["reservas"]
  end

  def test_csv_export_includes_header_and_active_loan
    @gestao.emprestar("livro", "ana")
    csv = CSV.parse(@gestao.exportar_csv, headers: true)
    assert_equal 1, csv.length
    assert_equal "livro", csv.first["item_id"]
    assert_equal "Livro Ruby", csv.first["nome"]
    assert_equal "ana", csv.first["participante_id"]
  end

  def test_csv_export_of_overdue_loans_preserves_schema_order_and_state
    @gestao.emprestar("furadeira", "ana", dias: 1)
    @gestao.emprestar("camera", "bia", dias: 1)
    @gestao.emprestar("livro", "caio", dias: 2)
    original = @gestao.snapshot

    completo = CSV.parse(@gestao.exportar_csv, headers: true)
    atrasados = CSV.parse(@gestao.exportar_csv(atrasados_em: DIA + 2), headers: true)
    assert_equal %w[camera furadeira livro], completo.map { |linha| linha["item_id"] }
    assert_equal %w[camera furadeira], atrasados.map { |linha| linha["item_id"] }
    assert_equal completo.headers, atrasados.headers

    vazio = CSV.parse(@gestao.exportar_csv(atrasados_em: DIA + 1), headers: true)
    assert_empty vazio
    assert_equal completo.headers, vazio.headers
    assert_raises(ArgumentError) { @gestao.exportar_csv(atrasados_em: "2026-11-10") }
    assert_equal original, @gestao.snapshot
  end

  def test_csv_export_is_valid_when_no_loans_exist
    csv = CSV.parse(@gestao.exportar_csv, headers: true)
    assert_empty csv
    assert_includes csv.headers, "prazo"
  end

  def test_snapshots_do_not_expose_internal_mutable_state
    participants = @gestao.participantes
    participants.first["nome"] = "Adulterado"
    @gestao.itens.first["nome"] = "Adulterado"
    @gestao.snapshot["participantes"].clear
    assert_equal "Ana Silva", @gestao.participantes.first["nome"]
    assert_equal 4, @gestao.itens.size
  end

  def test_return_cannot_precede_a_renewal_even_after_restore
    @gestao.emprestar("livro", "ana")
    @gestao.renovar("livro", "ana", data: DIA + 3)
    @gestao.renovar("livro", "ana", data: DIA + 1)
    @gestao.reservar("livro", "bia")

    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restaurado = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      [@gestao, restaurado].each do |gestao|
        antes = gestao.snapshot
        erro = assert_raises(ArgumentError) { gestao.devolver("livro", data: DIA + 2) }
        assert_match(/devolução anterior a uma renovação/, erro.message)
        assert_equal antes, gestao.snapshot
        refute gestao.catalogo.disponivel?("livro")

        devolvido = gestao.devolver("livro", data: DIA + 3)
        assert_equal (DIA + 3).iso8601, devolvido["devolucao"]
        assert gestao.catalogo.disponivel?("livro")
        assert_equal ["bia"], gestao.lista_espera("livro")
      end
    end
  end

  def test_next_loan_cannot_precede_a_recorded_return_even_after_restore
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.devolver("livro", data: DIA + 3)
    @gestao.emprestar("camera", "caio")
    @gestao.devolver("camera", data: DIA + 7)

    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restaurada = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      [@gestao, restaurada].each do |gestao|
        antes = gestao.snapshot
        erro = assert_raises(ArgumentError) { gestao.emprestar("livro", "bia", data: DIA + 2) }
        assert_match(/retirada anterior à última devolução/, erro.message)
        assert_equal antes, gestao.snapshot
        assert gestao.catalogo.disponivel?("livro")
        assert_equal ["bia"], gestao.lista_espera("livro")

        emprestimo = gestao.emprestar("livro", "bia", data: DIA + 3)
        assert_equal (DIA + 3).iso8601, emprestimo.fetch("retirada")
        assert_empty gestao.lista_espera("livro")
      end
    end
  end

  def test_restored_history_uses_newest_return_date_not_last_appended_event
    @gestao.emprestar("livro", "ana")
    @gestao.devolver("livro", data: DIA + 7)

    Dir.mktmpdir do |dir|
      path = File.join(dir, "historico-antigo.json")
      legado = @gestao.snapshot
      historico = legado.fetch("historico")
      retorno = historico.last
      historico << retorno.merge("sequencia" => historico.length + 1, "tipo" => "emprestado",
                                 "participante_id" => "caio", "data" => (DIA + 1).iso8601)
      historico << retorno.merge("sequencia" => historico.length + 1,
                                 "participante_id" => "caio", "data" => (DIA + 3).iso8601)
      historico << retorno.merge("sequencia" => historico.length + 1, "data" => "data antiga inválida")
      File.write(path, JSON.generate(legado))

      gestao = EmprestaComunidade::Gestao.carregar(path)
      antes = gestao.snapshot
      assert_raises(ArgumentError) { gestao.emprestar("livro", "bia", data: DIA + 4) }
      assert_equal antes, gestao.snapshot
      assert_equal (DIA + 7).iso8601, gestao.emprestar("livro", "bia", data: DIA + 7).fetch("retirada")
    end
  end

  def test_history_filters_by_type_and_item
    @gestao.emprestar("livro", "ana")
    @gestao.devolver("livro")
    assert_equal 1, @gestao.historico(tipo: "emprestado", item_id: "livro").length
    assert_equal 1, @gestao.historico(tipo: "devolvido", participante_id: "ana").length
    assert_equal [], @gestao.historico(tipo: "devolvido", item_id: "camera")
  end

  def test_history_filters_use_normalized_item_and_participant_ids
    @gestao.emprestar("livro", "ana")
    @gestao.emprestar("camera", "bia")
    @gestao.devolver("livro")
    original = @gestao.snapshot

    esperado = @gestao.historico(tipo: "devolvido", item_id: "livro", participante_id: "ana")
    assert_equal 1, esperado.length
    assert_equal esperado, @gestao.historico(tipo: "devolvido", item_id: "  livro ",
                                              participante_id: " ana  ")
    assert_empty @gestao.historico(item_id: "LIVRO", participante_id: "ana")
    assert_empty @gestao.historico(item_id: "desconhecido")
    assert_equal original, @gestao.snapshot
  end

  def test_persistence_roundtrip_preserves_loan_and_waitlist
    @gestao.emprestar("livro", "ana", dias: 4)
    @gestao.reservar("livro", "bia")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      assert_equal path, @gestao.salvar(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal @gestao.snapshot, restored.snapshot
      assert_equal ["bia"], restored.lista_espera("livro")
      restored.devolver("livro")
      restored.emprestar("livro", "bia")
      assert_equal "bia", restored.emprestimos_ativos.first["participante_id"]
    end
  end

  def test_persistence_preserves_waitlist_after_item_is_returned
    @gestao.emprestar("livro", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.reservar("livro", "caio")
    @gestao.devolver("livro")

    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal original, File.binread(path)
      assert_equal @gestao.snapshot, restored.snapshot
      assert_equal %w[bia caio], restored.lista_espera("livro")
      assert_raises(ArgumentError) { restored.emprestar("livro", "caio") }
      restored.emprestar("livro", "bia")
      assert_equal ["caio"], restored.lista_espera("livro")
    end
  end

  def test_persistence_rejects_invalid_waitlists_without_touching_backup
    @gestao.emprestar("livro", "ana")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      invalid_waitlists = [
        {"nao-cadastrado" => ["bia"]},
        {"livro" => ["nao-cadastrado"]},
        {"livro" => ["bia", " bia "]},
        {"livro" => ["ana"]},
        {"livro" => "bia"}
      ]
      invalid_waitlists.each do |queues|
        original = JSON.generate(@gestao.snapshot.merge("filas" => queues)).b
        File.binwrite(path, original)
        assert_raises(ArgumentError) do
          EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
        end
        assert_equal original, File.binread(path)
      end
    end
  end

  def test_restores_maximum_active_loans_and_counts_participants_separately
    %w[furadeira livro camera].each { |item| @gestao.emprestar(item, "ana") }
    @gestao.emprestar("kit", "bia")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal 3, restored.emprestimos_de("ana").length
      assert_equal 1, restored.emprestimos_de("bia").length
      assert_equal @gestao.snapshot, restored.snapshot
      assert_equal original, File.binread(path)
    end
  end

  def test_rejects_inconsistent_active_loan_count_without_changing_backup
    %w[furadeira livro camera].each { |item| @gestao.emprestar(item, "ana") }
    @gestao.emprestar("kit", "bia")
    data = @gestao.snapshot
    data.fetch("ativos").find { |loan| loan["item_id"] == "kit" }["participante_id"] = "ana"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "inconsistente.json")
      original = JSON.generate(data).b
      File.binwrite(path, original)
      error = assert_raises(ArgumentError) do
        EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      end
      assert_match(/limite de empréstimos ativos/, error.message)
      assert_equal original, File.binread(path)
      assert_equal 3, @gestao.emprestimos_de("ana").length
    end
  end

  def test_backup_reports_the_position_of_a_non_object_record
    @gestao.emprestar("furadeira", "ana")
    original = @gestao.snapshot
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      %w[participantes itens ativos historico].each do |field|
        [nil, [], "registro incompleto"].each do |value|
          data = JSON.parse(JSON.generate(original))
          index = data.fetch(field).length
          data.fetch(field) << value
          serialized = JSON.generate(data)
          File.binwrite(path, serialized)
          error = assert_raises(ArgumentError) do
            EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
          end
          assert_includes error.message, "#{field}[#{index}]"
          assert_equal serialized.b, File.binread(path)
        end
      end
    end
    assert_equal original, @gestao.snapshot
  end

  def test_persistence_preserves_renewal_count
    @gestao.emprestar("livro", "ana")
    @gestao.renovar("livro", "ana")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal 1, restored.emprestimos_ativos.first["renovacoes"]
      assert_equal "2026-11-29", restored.emprestimos_ativos.first["prazo"]
    end
  end

  def test_persistence_roundtrip_with_long_renewed_period
    @gestao.emprestar("livro", "ana", dias: 90)
    @gestao.renovar("livro", "ana", dias: 90)
    @gestao.renovar("livro", "ana", dias: 90)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal 2, restored.emprestimos_ativos.first["renovacoes"]
      assert_equal (DIA + 270).iso8601, restored.emprestimos_ativos.first["prazo"]
      assert_equal @gestao.snapshot, restored.snapshot
    end
  end

  def test_backup_rejects_duration_inconsistent_with_number_of_renewals
    @gestao.emprestar("livro", "ana", dias: 90)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      [[0, 91], [1, 181], [1, 1], [2, 2]].each do |renovacoes, duracao|
        backup = @gestao.snapshot
        loan = backup.fetch("ativos").first
        loan["renovacoes"] = renovacoes
        loan["prazo"] = (DIA + duracao).iso8601
        serialized = JSON.generate(backup)
        File.write(path, serialized)

        error = assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
        assert_match(/prazo.*renovações/, error.message)
        assert_equal serialized.b, File.binread(path)
      end
    end
  end

  def test_backup_preserves_minimum_duration_after_two_renewals
    @gestao.emprestar("livro", "ana", dias: 1)
    2.times { @gestao.renovar("livro", "ana", dias: 1) }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal (DIA + 3).iso8601, restored.emprestimos_ativos.first.fetch("prazo")
      assert_equal @gestao.snapshot, restored.snapshot
    end
  end

  def test_invalid_json_and_schema_are_rejected
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      File.write(path, "{não é json")
      assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
      File.write(path, '{"versao":2}')
      assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
      File.write(path, '{"versao":1,"participantes":[],"itens":[],"ativos":[],"filas":[],"historico":[]}')
      assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
    end
  end

  def test_backup_rejects_duplicate_json_keys_without_exposing_contents
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.emprestar("livro", "ana")
      @gestao.reservar("livro", "bia")
      original = JSON.generate(@gestao.snapshot)
      variants = [
        original.sub('"versao":1', '"versao":0,"versao":1'),
        original.sub('"ativos":', '"ativos":[],"ativos":'),
        original.sub('"nome":"Ana Silva"', '"nome":"PRIVATE_NAME","nome":"Ana Silva"'),
        original.sub('"prazo":', '"prazo":"PRIVATE_DATE","pr\\u0061zo":'),
        original.sub('"filas":{"livro":', '"filas":{"livro":[],"livro":')
      ]
      variants.each do |serialized|
        refute_equal original, serialized
        File.binwrite(path, serialized)
        erro = assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
        refute_includes erro.message, "PRIVATE_"
        assert_nil erro.cause
        assert_equal serialized.b, File.binread(path)
      end
      File.binwrite(path, original)
      assert_equal @gestao.snapshot, EmprestaComunidade::Gestao.carregar(path).snapshot
    end
  end

  def test_backup_errors_do_not_expose_fictitious_private_contents
    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.emprestar("livro", "ana")
      data = @gestao.snapshot
      data.fetch("ativos").first["prazo"] = "PRIVATE_DATE"
      invalid = ['{"notas":"PRIVATE_NOTE",', JSON.generate(data)]
      invalid.each do |serialized|
        File.binwrite(path, serialized)
        error = assert_raises(ArgumentError) { EmprestaComunidade::Gestao.carregar(path) }
        refute_includes error.message, "PRIVATE_"
        assert_nil error.cause
        assert_equal serialized.b, File.binread(path)
      end
    end
  end

  def test_queue_summary_shows_which_items_can_be_collected_without_personal_data
    @gestao.emprestar("livro", "ana")
    @gestao.emprestar("camera", "ana")
    @gestao.reservar("livro", "bia")
    @gestao.reservar("livro", "caio")
    @gestao.reservar("camera", "caio")
    @gestao.devolver("livro")
    antes = @gestao.snapshot

    esperado = [
      {"item_id" => "camera", "reservas" => 1, "disponivel_para_primeiro" => false},
      {"item_id" => "livro", "reservas" => 2, "disponivel_para_primeiro" => true}
    ]
    assert_equal esperado, @gestao.resumo_filas
    @gestao.resumo_filas.first["item_id"].replace("outro")
    assert_equal antes, @gestao.snapshot
    assert_equal esperado, @gestao.resumo_filas

    Dir.mktmpdir do |dir|
      path = File.join(dir, "estado.json")
      @gestao.salvar(path)
      original = File.binread(path)
      restaurada = EmprestaComunidade::Gestao.carregar(path, hoje: -> { DIA })
      assert_equal esperado, restaurada.resumo_filas
      assert_equal original, File.binread(path)
    end

    @gestao.cancelar_reserva("camera", "caio")
    assert_equal [esperado.last], @gestao.resumo_filas
    @gestao.emprestar("livro", "bia")
    assert_equal [{"item_id" => "livro", "reservas" => 1, "disponivel_para_primeiro" => false}],
                 @gestao.resumo_filas
  end

  def test_legacy_catalog_remains_compatible
    catalogo = Catalogo.new
    item = catalogo.cadastrar("antigo", "Item antigo")
    assert_same item, catalogo.emprestar("antigo")
    catalogo.devolver(item)
    assert catalogo.disponivel?("antigo")
  end
end
