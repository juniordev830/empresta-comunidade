require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class PrimeiroEmprestimoTest < Minitest::Test
  def test_exemplo_completo_sem_alterar_arquivo_do_usuario
    script = File.expand_path("../examples/primeiro_emprestimo.rb", __dir__)
    Dir.mktmpdir do |dir|
      habitual = File.join(dir, "estado.json")
      File.write(habitual, "arquivo fictício\n")
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, chdir: dir)
      assert status.success?, stderr
      assert_empty stderr
      assert_equal [
        "Atrasos antes da devolução: 1",
        "item_id,nome,categoria,participante_id,retirada,prazo,renovacoes",
        "furadeira,Furadeira,ferramenta,bia,2026-11-16,2026-11-30,0",
        "Empréstimos ativos após restaurar: 1"
      ], stdout.lines(chomp: true)
      assert_equal "arquivo fictício\n", File.read(habitual)
      assert_equal ["estado.json"], Dir.children(dir)
    end
  end
end
