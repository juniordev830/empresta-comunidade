# frozen_string_literal: true

require "minitest/autorun"
require "csv"
require "date"
require "tmpdir"
require_relative "../lib/empresta_comunidade/gestao"

class CsvSecurityTest < Minitest::Test
  TODAY = Date.new(2026, 11, 11)

  def setup
    @app = EmprestaComunidade::Gestao.new(hoje: -> { TODAY })
    @app.cadastrar_participante("@planilha", "Pessoa ficticia")
    @app.cadastrar_participante("pessoa-normal", "Outro teste")
  end

  def test_formula_prefixes_are_escaped_only_in_export
    @app.cadastrar_item("=item1", "=1+1", categoria: "livro")
    @app.cadastrar_item("mais", "+SOMA(1;2)", categoria: "outro")
    @app.cadastrar_item("menos", "-42", categoria: "outro")
    @app.cadastrar_item("arroba", "@funcao", categoria: "outro")
    @app.emprestar("=item1", "@planilha")
    @app.emprestar("mais", "pessoa-normal")
    @app.emprestar("menos", "pessoa-normal")
    @app.emprestar("arroba", "pessoa-normal")

    original = @app.snapshot
    rows = CSV.parse(@app.exportar_csv, headers: true)
    assert_equal 4, rows.length
    by_id = rows.to_h { |row| [row["item_id"], row] }
    assert_equal "'=1+1", by_id.fetch("'=item1")["nome"]
    assert_equal "'@planilha", by_id.fetch("'=item1")["participante_id"]
    assert_equal "'+SOMA(1;2)", by_id.fetch("mais")["nome"]
    assert_equal "'-42", by_id.fetch("menos")["nome"]
    assert_equal "'@funcao", by_id.fetch("arroba")["nome"]
    assert_equal original, @app.snapshot
    assert_equal "=1+1", @app.itens.find { |item| item["id"] == "=item1" }["nome"]
  end

  def test_unicode_format_and_spaces_cannot_hide_formulas
    zwsp = "\u200B"
    nbsp = "\u00A0"
    @app.cadastrar_item("f1", "#{zwsp}=1+2", categoria: "outro")
    @app.cadastrar_item("f2", "#{nbsp}@funcao", categoria: "outro")
    @app.emprestar("f1", "@planilha")
    @app.emprestar("f2", "pessoa-normal")

    rows = CSV.parse(@app.exportar_csv, headers: true)
    assert_equal "'" + zwsp + "=1+2", rows[0]["nome"]
    assert_equal "'" + nbsp + "@funcao", rows[1]["nome"]
  end

  def test_control_prefix_in_legacy_participant_id_cannot_hide_formula
    ["\u0085=1+2", "\u009F@funcao", "\u007F+42", "\u0001-42"].each_with_index do |id, index|
      @app.cadastrar_participante(id, "Participante fictício")
      @app.cadastrar_item("item#{index}", "Item fictício")
      @app.emprestar("item#{index}", id)
    end
    before = @app.snapshot

    rows = CSV.parse(@app.exportar_csv, headers: true).to_a.drop(1)
    expected = before.fetch("ativos").map { |loan| "'" + loan.fetch("participante_id") }
    assert_equal expected, rows.map { |row| row[3] }
    assert_equal before, @app.snapshot
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fixture.json")
      @app.salvar(path)
      original = File.binread(path)
      restored = EmprestaComunidade::Gestao.carregar(path, hoje: -> { TODAY })
      assert_equal @app.exportar_csv, restored.exportar_csv
      assert_equal before, restored.snapshot
      assert_equal original, File.binread(path)
    end
  end

  def test_safe_values_and_numeric_counters_are_preserved
    @app.cadastrar_item("livro", "Livro de matematica", categoria: "livro")
    @app.emprestar("livro", "pessoa-normal")
    row = CSV.parse(@app.exportar_csv, headers: true).first
    assert_equal "livro", row["item_id"]
    assert_equal "Livro de matematica", row["nome"]
    assert_equal "0", row["renovacoes"]
    assert_equal "2026-11-25", row["prazo"]
  end

  def test_csv_selects_only_due_dates_in_inclusive_interval
    @app.cadastrar_item("antes", "Antes")
    @app.cadastrar_item("=inicio", "=Início")
    @app.cadastrar_item("fim", "Fim")
    @app.cadastrar_item("depois", "Depois")
    @app.emprestar("antes", "@planilha", dias: 1)
    @app.emprestar("=inicio", "@planilha", dias: 2)
    @app.emprestar("fim", "pessoa-normal", dias: 4)
    @app.emprestar("depois", "pessoa-normal", dias: 5)
    before = @app.snapshot
    complete = @app.exportar_csv
    rows = CSV.parse(@app.exportar_csv(de: TODAY + 2, ate: TODAY + 4), headers: true)
    assert_equal ["'=inicio", "fim"], rows.map { |row| row["item_id"] }
    assert_equal "'=Início", rows.first["nome"]
    assert_equal "'@planilha", rows.first["participante_id"]
    assert_equal CSV.parse(complete, headers: true).headers, rows.headers
    assert_empty CSV.parse(@app.exportar_csv(de: TODAY + 6, ate: TODAY + 6), headers: true)
    assert_equal before, @app.snapshot
    assert_equal complete, @app.exportar_csv
  end

  def test_csv_rejects_partial_invalid_or_conflicting_date_filters
    before = @app.snapshot
    [
      { de: TODAY }, { ate: TODAY }, { de: false, ate: TODAY },
      { de: TODAY, ate: TODAY - 1 }, { de: TODAY.iso8601, ate: TODAY },
      { de: TODAY, ate: TODAY, atrasados_em: TODAY }
    ].each do |filters|
      assert_raises(ArgumentError) { @app.exportar_csv(**filters) }
    end
    assert_equal before, @app.snapshot
  end

  def test_empty_csv_retains_header
    table = CSV.parse(@app.exportar_csv, headers: true)
    assert_empty table
    assert_equal %w[item_id nome categoria participante_id retirada prazo renovacoes], table.headers
  end
end
