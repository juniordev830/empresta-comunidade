# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../lib/empresta_comunidade/gestao"

class SnapshotFilesTest < Minitest::Test
  Gestao = EmprestaComunidade::Gestao

  def test_link_is_not_read_or_replaced
    Dir.mktmpdir do |dir|
      source = File.join(dir, "estado.json")
      link = File.join(dir, "alias.json")
      gestao = Gestao.new
      gestao.salvar(source)
      before = File.binread(source)
      File.symlink(source, link)
      assert_raises(ArgumentError) { Gestao.carregar(link) }
      assert_raises(ArgumentError) { gestao.salvar(link) }
      assert_equal before, File.binread(source)
      assert File.symlink?(link)
    end
  end

  def test_snapshot_bound_and_private_error
    Dir.mktmpdir do |dir|
      path = File.join(dir, "PRIVATE_FIXTURE.json")
      data = JSON.generate(Gestao.new.snapshot)
      File.binwrite(path, data.ljust(5 * 1024 * 1024, " "))
      assert_equal Gestao.new.snapshot, Gestao.carregar(path).snapshot
      File.open(path, "ab") { |file| file.write(" ") }
      error = assert_raises(ArgumentError) { Gestao.carregar(path) }
      assert_match(/5 MiB/, error.message)
      error = assert_raises(ArgumentError) { Gestao.carregar(path + ".missing") }
      refute_includes error.message, "PRIVATE_FIXTURE"
      assert_nil error.cause
    end
  end

  def test_empty_snapshot_is_invalid_without_publishing_copy
    Dir.mktmpdir do |dir|
      path = File.join(dir, "empty.json")
      copy = File.join(dir, "backup.json")
      File.binwrite(path, "")
      assert_raises(ArgumentError) { Gestao.carregar(path) }
      assert_raises(ArgumentError) { Gestao.criar_backup(path, copy) }
      refute File.exist?(copy)
      assert_equal "", File.binread(path)
    end
  end

  def test_fifo_is_not_opened
    Dir.mktmpdir do |dir|
      path = File.join(dir, "pipe")
      File.mkfifo(path)
      assert_raises(ArgumentError) { Gestao.carregar(path) }
      assert_raises(ArgumentError) { Gestao.new.salvar(path) }
      assert File.ftype(path) == "fifo"
    end
  end

  def test_backup_uses_exact_bytes_and_refuses_overwrite
    Dir.mktmpdir do |dir|
      source = File.join(dir, "estado.json")
      copy = File.join(dir, "backup.json")
      gestao = Gestao.new
      gestao.cadastrar_participante("p", "Pessoa fictícia")
      gestao.cadastrar_item("i", "Item fictício")
      gestao.emprestar("i", "p")
      gestao.salvar(source)
      original = File.binread(source)
      assert_equal copy, Gestao.criar_backup(source, copy)
      assert_equal original, File.binread(copy)
      assert_equal gestao.snapshot, Gestao.carregar(copy).snapshot
      assert_equal 0, File.stat(copy).mode & 0o077
      assert_raises(ArgumentError) { Gestao.criar_backup(source, copy) }
      assert_raises(ArgumentError) { Gestao.criar_backup(source, source) }
      assert_equal original, File.binread(source)
      File.binwrite(source, "{inválido")
      absent = File.join(dir, "ausente.json")
      assert_raises(ArgumentError) { Gestao.criar_backup(source, absent) }
      refute File.exist?(absent)
      assert_equal original, File.binread(copy)
      assert_empty Dir.glob(File.join(dir, "empresta-*"))
    end
  end
end
