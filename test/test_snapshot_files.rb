# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require_relative "../lib/empresta_comunidade/gestao"

class SnapshotFilesTest < Minitest::Test
  Gestao = EmprestaComunidade::Gestao

  def test_save_preserves_exact_filename_without_trimming
    skip "nomes com espaço final dependem do sistema de arquivos" if Gem.win_platform?
    Dir.mktmpdir do |dir|
      original = File.join(dir, "estado.json")
      destination = original + " "
      gestao = Gestao.new
      gestao.salvar(original)
      before = File.binread(original)
      gestao.cadastrar_item("i", "Item fictício")
      result = gestao.salvar(destination)
      assert_equal before, File.binread(original)
      assert_equal destination, result
      assert_equal gestao.snapshot, Gestao.carregar(destination).snapshot
      assert_equal gestao.snapshot, Gestao.carregar(Gestao.criar_backup(destination, destination + "backup")).snapshot
    end
  end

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

  def test_hard_link_cannot_leave_diverging_snapshot_names
    Dir.mktmpdir do |dir|
      source = File.join(dir, "estado.json")
      link = File.join(dir, "alias.json")
      copy = File.join(dir, "backup.json")
      gestao = Gestao.new
      gestao.cadastrar_participante("p", "Pessoa fictícia", contato: "contato@example.test")
      gestao.salvar(source)
      File.link(source, link)
      before = File.binread(source)

      gestao.cadastrar_item("i", "Item fictício")
      [source, link].each do |path|
        error = assert_raises(ArgumentError) { gestao.salvar(path) }
        assert_match(/links físicos/, error.message)
        assert_equal before, File.binread(source)
        assert_equal before, File.binread(link)
        assert_equal File.stat(source).ino, File.stat(link).ino
      end
      assert_empty Dir.glob(File.join(dir, "empresta-*"))
      assert_equal copy, Gestao.criar_backup(link, copy)
      assert_equal before, File.binread(copy)
      refute_equal File.stat(source).ino, File.stat(copy).ino
      assert_equal Gestao.carregar(source).snapshot, Gestao.carregar(copy).snapshot

      File.unlink(link)
      assert_equal source, gestao.salvar(source)
      assert_equal gestao.snapshot, Gestao.carregar(source).snapshot
      assert_equal before, File.binread(copy)
    end
  end

  def test_hard_link_created_while_preparing_snapshot_is_refused
    Dir.mktmpdir do |dir|
      source = File.join(dir, "estado.json")
      link = File.join(dir, "alias.json")
      gestao = Gestao.new
      gestao.salvar(source)
      before = File.binread(source)
      gestao.cadastrar_item("i", "Item fictício")

      create = Tempfile.method(:create)
      with_alias = lambda do |*args, &block|
        File.link(source, link)
        create.call(*args, &block)
      end
      Tempfile.stub(:create, with_alias) do
        error = assert_raises(ArgumentError) { gestao.salvar(source) }
        assert_match(/links físicos/, error.message)
      end
      assert_equal before, File.binread(source)
      assert_equal before, File.binread(link)
      assert_equal File.stat(source).ino, File.stat(link).ino
      assert_empty Dir.glob(File.join(dir, "empresta-*"))
    end
  end

  def test_detects_changed_or_created_destination_during_snapshot_write
    Dir.mktmpdir do |dir|
      gestao = Gestao.new
      gestao.cadastrar_item("i", "Item fictício")
      concorrente = Gestao.new
      concorrente.cadastrar_participante("p", "Pessoa fictícia")
      bytes = JSON.pretty_generate(concorrente.snapshot)
      %i[alterado substituido criado removido].each do |cenario|
        source = File.join(dir, "#{cenario}.json")
        gestao.salvar(source) unless cenario == :criado
        create = Tempfile.method(:create)
        alteracao = lambda do |*args, &block|
          case cenario
          when :substituido
            replacement = File.join(dir, "replacement.json")
            File.binwrite(replacement, bytes)
            File.rename(replacement, source)
          when :removido
            File.unlink(source)
          else
            File.binwrite(source, bytes)
          end
          create.call(*args, &block)
        end

        Tempfile.stub(:create, alteracao) do
          error = assert_raises(ArgumentError) { gestao.salvar(source) }
          assert_match(/destino alterado/, error.message)
          refute_includes error.message, source
        end
        if cenario == :removido
          refute File.exist?(source)
        else
          assert_equal bytes.b, File.binread(source)
          assert_equal concorrente.snapshot, Gestao.carregar(source).snapshot
        end
        assert_empty Dir.glob(File.join(dir, "empresta-*"))
      end
    end
  end

  def test_read_rejects_changes_detected_before_open_or_during_read
    Dir.mktmpdir do |dir|
      source = File.join(dir, "PRIVATE_FIXTURE.json")
      copy = File.join(dir, "backup.json")
      gestao = Gestao.new
      gestao.salvar(source)
      original = File.binread(source)
      changed = Gestao.new
      changed.cadastrar_item("i", "Item fictício")
      replacement = JSON.pretty_generate(changed.snapshot).b
      [:before_open, :during_read].product([:carregar, :criar_backup]).each do |scenario, operation|
        File.binwrite(source, original)
        real_open = File.method(:open)
        intercept = lambda do |path, *args, &block|
          next real_open.call(path, *args, &block) unless path == source
          if scenario == :before_open
            File.binwrite(source + ".new", replacement)
            File.rename(source + ".new", source)
          end
          real_open.call(path, *args) do |file|
            real_read = file.method(:read)
            alter_read = lambda do |size|
              data = real_read.call(size)
              File.binwrite(source, replacement)
              data
            end
            if scenario == :during_read
              file.stub(:read, alter_read) { block.call(file) }
            else
              block.call(file)
            end
          end
        end
        error = File.stub(:open, intercept) do
          assert_raises(ArgumentError) do
            operation == :carregar ? Gestao.carregar(source) : Gestao.criar_backup(source, copy)
          end
        end
        assert_match(/origem alterada/, error.message)
        refute_includes error.message, "PRIVATE_FIXTURE"
        assert_nil error.cause
        refute File.exist?(copy)
        assert_equal replacement, File.binread(source)
        assert_equal changed.snapshot, Gestao.carregar(source).snapshot
      end
      assert_equal copy, Gestao.criar_backup(source, copy)
      assert_equal replacement, File.binread(copy)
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

  def test_invalid_utf8_and_lone_surrogate_do_not_escape_or_publish_backup
    Dir.mktmpdir do |dir|
      source = File.join(dir, "estado.json")
      copy = File.join(dir, "backup.json")
      gestao = Gestao.new
      gestao.cadastrar_participante("p", "Pessoa fictícia 😀")
      gestao.salvar(source)
      valid = File.binread(source)
      assert_equal gestao.snapshot, Gestao.carregar(source).snapshot

      invalid_values = ["PRIVATE_FIXTURE\xFF".b, 'PRIVATE_FIXTURE\\uDC00'.b]
      invalid_values.each do |invalid|
        malformed = valid.sub("participante_cadastrado", invalid)
        File.binwrite(source, malformed)
        [-> { Gestao.carregar(source) }, -> { Gestao.criar_backup(source, copy) }].each do |operation|
          error = assert_raises(ArgumentError, &operation)
          assert_match(/UTF-8/, error.message)
          refute_includes error.message, "PRIVATE_FIXTURE"
          assert_nil error.cause
        end
        assert_equal malformed, File.binread(source)
        refute File.exist?(copy)
      end
      assert_empty Dir.glob(File.join(dir, "empresta-*"))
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
