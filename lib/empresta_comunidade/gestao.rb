# frozen_string_literal: true

require "csv"
require "date"
require "json"
require "tempfile"
require_relative "../empresta_comunidade"

module EmprestaComunidade
  # Camada de aplicação sobre o catálogo original. Não altera a API de Catalogo.
  # Todos os dados são locais; não há contas, rede nem serviços externos.
  class Gestao
    MAX_SNAPSHOT_BYTES = 5 * 1024 * 1024
    MAX_EMPRESTIMOS = 3
    MAX_RENOVACOES = 2
    PRAZO_PADRAO = 14
    MAX_DIAS_POR_PERIODO = 90
    CATEGORIAS = %w[livro ferramenta equipamento outro].freeze

    # JSON normally keeps the last occurrence of a member, hiding corruption.
    # Reject ambiguity before any records are restored, without echoing keys.
    class BackupObject < Hash
      def []=(key, value)
        raise ArgumentError, "chave duplicada no backup", cause: nil if key?(key)

        super
      end
    end
    private_constant :BackupObject

    attr_reader :catalogo

    def initialize(catalogo: Catalogo.new, hoje: -> { Date.today })
      raise ArgumentError, "relógio inválido" unless hoje.respond_to?(:call)

      @catalogo = catalogo
      @hoje = hoje
      @participantes = {}
      @metadados = {}
      @ativos = {}
      @filas = Hash.new { |hash, key| hash[key] = [] }
      @historico = []
      @sequencia = 0
    end

    def cadastrar_participante(id, nome, contato: nil)
      id = texto_obrigatorio(id, "id")
      nome = texto_obrigatorio(nome, "nome")
      # O catálogo legado recusa nomes com controles ao registrar empréstimos.
      raise ArgumentError, "nome contém caracteres de controle" if nome.match?(/[[:cntrl:]]/)
      raise ArgumentError, "participante já cadastrado" if @participantes.key?(id)
      contato = texto_opcional(contato, "contato")

      @participantes[id] = { "id" => id, "nome" => nome, "contato" => contato }
      registrar("participante_cadastrado", participante_id: id)
      copia(@participantes.fetch(id))
    end

    def participantes
      @participantes.values.sort_by { |p| p.fetch("id") }.map { |p| copia(p) }
    end

    def cadastrar_item(id, nome, categoria: "outro", descricao: nil)
      id = texto_obrigatorio(id, "id")
      nome = texto_obrigatorio(nome, "nome")
      categoria = texto_obrigatorio(categoria, "categoria").downcase
      raise ArgumentError, "categoria inválida" unless CATEGORIAS.include?(categoria)
      descricao = texto_opcional(descricao, "descrição")

      item = @catalogo.cadastrar(id, nome)
      @metadados[id] = {
        "id" => item.id, "nome" => item.nome,
        "categoria" => categoria, "descricao" => descricao
      }
      registrar("item_cadastrado", item_id: id)
      copia(@metadados.fetch(id))
    end

    def itens
      @metadados.keys.sort.map { |id| apresentar_item(id) }
    end

    def pesquisar(termo: nil, categoria: nil, disponivel: nil)
      unless categoria.nil?
        categoria = texto_obrigatorio(categoria, "categoria").downcase
        raise ArgumentError, "categoria inválida" unless CATEGORIAS.include?(categoria)
      end
      unless disponivel.nil? || disponivel == true || disponivel == false
        raise ArgumentError, "disponivel deve ser booleano"
      end
      termo = texto_opcional(termo, "termo")
      termo = normalizar_busca(termo) if termo
      return [] if termo == ""

      itens.select do |item|
        categoria_ok = categoria.nil? || item.fetch("categoria") == categoria
        disponibilidade_ok = disponivel.nil? || item.fetch("disponivel") == disponivel
        next false unless categoria_ok && disponibilidade_ok
        next true if termo.nil?

        texto = [item.fetch("id"), item.fetch("nome"), item["descricao"]].compact.join(" ")
        normalizar_busca(texto).include?(termo)
      end
    end

    def emprestar(item_id, participante_id, dias: PRAZO_PADRAO, data: hoje)
      item_id = texto_obrigatorio(item_id, "item")
      participante_id = texto_obrigatorio(participante_id, "participante")
      participante = participante!(participante_id)
      item!(item_id)
      data = data_valida(data)
      dias = dias_validos(dias)
      raise ArgumentError, "item indisponível" unless @catalogo.disponivel?(item_id)
      ultima_devolucao = data_da_ultima_devolucao(item_id)
      if ultima_devolucao && data < ultima_devolucao
        raise ArgumentError, "retirada anterior à última devolução"
      end
      raise ArgumentError, "limite de empréstimos atingido" if emprestimos_de(participante_id).length >= MAX_EMPRESTIMOS

      fila = @filas.fetch(item_id, [])
      if !fila.empty? && fila.first != participante_id
        raise ArgumentError, "item reservado para outra pessoa"
      end

      @catalogo.emprestar(
        item_id, pessoa: participante.fetch("nome"),
        data_emprestimo: data, prazo: data + dias
      )
      fila.shift if fila.first == participante_id
      @ativos[item_id] = {
        "item_id" => item_id, "participante_id" => participante_id,
        "retirada" => data.iso8601, "prazo" => (data + dias).iso8601,
        "renovacoes" => 0
      }
      registrar("emprestado", item_id: item_id, participante_id: participante_id, data: data)
      copia(@ativos.fetch(item_id))
    end

    def devolver(item_id, data: hoje)
      item_id = texto_obrigatorio(item_id, "item")
      data = data_valida(data)
      emprestimo = @ativos.fetch(item_id) { raise ArgumentError, "item não emprestado" }
      if data < Date.iso8601(emprestimo.fetch("retirada"))
        raise ArgumentError, "devolução anterior à retirada"
      end
      if emprestimo.fetch("renovacoes").positive? && renovado_depois_de?(emprestimo, data)
        raise ArgumentError, "devolução anterior a uma renovação"
      end

      registro = @catalogo.emprestimos_ativos.find { |loan| loan.item.id == item_id }
      raise ArgumentError, "catálogo inconsistente" unless registro

      @catalogo.devolver(registro.item)
      @ativos.delete(item_id)
      registrar("devolvido", item_id: item_id, participante_id: emprestimo.fetch("participante_id"), data: data)
      copia(emprestimo).merge("devolucao" => data.iso8601)
    end

    def renovar(item_id, participante_id, dias: 7, data: hoje)
      item_id = texto_obrigatorio(item_id, "item")
      participante_id = texto_obrigatorio(participante_id, "participante")
      data = data_valida(data)
      dias = dias_validos(dias)
      emprestimo = @ativos.fetch(item_id) { raise ArgumentError, "item não emprestado" }
      raise ArgumentError, "empréstimo de outra pessoa" unless emprestimo.fetch("participante_id") == participante_id
      raise ArgumentError, "limite de renovações" if emprestimo.fetch("renovacoes") >= MAX_RENOVACOES
      raise ArgumentError, "há reservas pendentes" unless @filas.fetch(item_id, []).empty?
      raise ArgumentError, "empréstimo vencido" if Date.iso8601(emprestimo.fetch("prazo")) < data
      raise ArgumentError, "data anterior à retirada" if data < Date.iso8601(emprestimo.fetch("retirada"))

      # O catálogo legado não expõe renovação. Recria o empréstimo somente
      # após todas as validações, preservando o identificador e a pessoa.
      registro = @catalogo.emprestimos_ativos.find { |loan| loan.item.id == item_id }
      raise ArgumentError, "catálogo inconsistente" unless registro
      novo_prazo = Date.iso8601(emprestimo.fetch("prazo")) + dias
      @catalogo.devolver(registro.item)
      @catalogo.emprestar(
        item_id, pessoa: participante!(participante_id).fetch("nome"),
        data_emprestimo: Date.iso8601(emprestimo.fetch("retirada")),
        prazo: novo_prazo
      )
      emprestimo["prazo"] = novo_prazo.iso8601
      emprestimo["renovacoes"] += 1
      registrar("renovado", item_id: item_id, participante_id: participante_id, data: data)
      copia(emprestimo)
    end

    def reservar(item_id, participante_id)
      item_id = texto_obrigatorio(item_id, "item")
      participante_id = texto_obrigatorio(participante_id, "participante")
      item!(item_id)
      participante!(participante_id)
      raise ArgumentError, "item está disponível" if @catalogo.disponivel?(item_id)
      raise ArgumentError, "você já possui o item" if @ativos.fetch(item_id)["participante_id"] == participante_id

      fila = @filas[item_id]
      raise ArgumentError, "reserva duplicada" if fila.include?(participante_id)
      fila << participante_id
      registrar("reservado", item_id: item_id, participante_id: participante_id)
      copiar_ids(fila)
    end

    def cancelar_reserva(item_id, participante_id)
      item_id = texto_obrigatorio(item_id, "item")
      participante_id = texto_obrigatorio(participante_id, "participante")
      fila = @filas.fetch(item_id, [])
      raise ArgumentError, "reserva inexistente" unless fila.delete(participante_id)

      registrar("reserva_cancelada", item_id: item_id, participante_id: participante_id)
      copiar_ids(fila)
    end

    def lista_espera(item_id)
      item_id = texto_obrigatorio(item_id, "item")
      item!(item_id)
      copiar_ids(@filas.fetch(item_id, []))
    end

    # Visão operacional das filas sem identificar quem está aguardando.
    def resumo_filas
      @filas.keys.sort.filter_map do |item_id|
        quantidade = @filas.fetch(item_id).size
        next if quantidade.zero?

        {
          "item_id" => item_id.dup,
          "reservas" => quantidade,
          "disponivel_para_primeiro" => @catalogo.disponivel?(item_id)
        }
      end
    end

    def emprestimos_de(participante_id)
      participante_id = texto_obrigatorio(participante_id, "participante")
      participante!(participante_id)
      @ativos.values.select { |e| e.fetch("participante_id") == participante_id }
             .sort_by { |e| e.fetch("prazo") }.map { |e| copia(e) }
    end

    def emprestimos_ativos
      @ativos.values.sort_by { |e| [e.fetch("prazo"), e.fetch("item_id")] }.map { |e| copia(e) }
    end

    # Consulta local de devoluções previstas, sem alterar empréstimos ou filas.
    def vencendo(de:, ate:)
      de = data_valida(de)
      ate = data_valida(ate)
      raise ArgumentError, "intervalo de prazos invertido" if de > ate

      emprestimos_ativos.select { |loan| Date.iso8601(loan.fetch("prazo")).between?(de, ate) }
    end

    # Resume devoluções previstas sem expor dados dos empréstimos.
    def resumo_vencimentos(de:, ate:)
      vencendo(de: de, ate: ate).map { |loan| loan.fetch("prazo") }.tally.map do |prazo, quantidade|
        { "prazo" => prazo.dup, "quantidade" => quantidade }
      end
    end

    def atrasados(data: hoje)
      data = data_valida(data)
      emprestimos_ativos.select { |e| Date.iso8601(e.fetch("prazo")) < data }
                        .map { |e| e.merge("dias_atraso" => (data - Date.iso8601(e.fetch("prazo"))).to_i) }
    end

    # Resume a fila de devoluções atrasadas sem expor identificadores.
    def resumo_atrasos(data: hoje)
      atrasados(data: data).group_by { |loan| loan.fetch("prazo") }.map do |prazo, loans|
        { "prazo" => prazo.dup, "dias_atraso" => loans.first.fetch("dias_atraso"), "quantidade" => loans.size }
      end
    end

    def historico(tipo: nil, item_id: nil, participante_id: nil, de: nil, ate: nil)
      de = data_valida(de) unless de.nil?
      ate = data_valida(ate) unless ate.nil?
      raise ArgumentError, "intervalo fora de ordem" if de && ate && de > ate
      tipo = texto_obrigatorio(tipo, "tipo") unless tipo.nil?
      item_id = texto_obrigatorio(item_id, "item") unless item_id.nil?
      participante_id = texto_obrigatorio(participante_id, "participante") unless participante_id.nil?
      eventos = @historico
      eventos = eventos.select { |e| e.fetch("tipo") == tipo } if tipo
      eventos = eventos.select { |e| e["item_id"] == item_id } if item_id
      eventos = eventos.select { |e| e["participante_id"] == participante_id } if participante_id
      if de || ate
        eventos = eventos.select do |evento|
          data = data_do_evento(evento)
          data && (!de || data >= de) && (!ate || data <= ate)
        end
      end
      eventos.map { |e| copia(e) }
    end

    # Contagem de movimentações registradas por dia, sem identificadores.
    def resumo_movimentacoes(de:, ate:)
      de = data_valida(de)
      ate = data_valida(ate)
      raise ArgumentError, "intervalo fora de ordem" if de > ate

      campos = { "emprestado" => "emprestimos", "renovado" => "renovacoes", "devolvido" => "devolucoes" }
      grupos = {}
      @historico.each do |evento|
        campo = campos[evento.fetch("tipo")]
        next unless campo

        data = data_do_evento(evento)
        next unless data && data.between?(de, ate)

        grupo = grupos[data] ||= { "data" => data.iso8601, "emprestimos" => 0,
                                  "renovacoes" => 0, "devolucoes" => 0 }
        grupo[campo] += 1
      end
      grupos.keys.sort.map { |data| grupos.fetch(data) }
    end

    # Panorama dos impedimentos atuais à renovação, sem identificar empréstimos.
    # A data é uma referência, não uma reconstrução do estado histórico.
    def resumo_renovacoes(data: hoje)
      data = data_valida(data)
      resumo = { "total" => @ativos.size, "elegiveis" => 0, "vencidos" => 0,
                 "limite" => 0, "com_reservas" => 0, "retirada_futura" => 0 }
      @ativos.each do |id, loan|
        estado = if Date.iso8601(loan.fetch("retirada")) > data
                   "retirada_futura"
                 elsif Date.iso8601(loan.fetch("prazo")) < data
                   "vencidos"
                 elsif loan.fetch("renovacoes") >= MAX_RENOVACOES
                   "limite"
                 elsif !@filas.fetch(id, []).empty?
                   "com_reservas"
                 else
                   "elegiveis"
                 end
        resumo[estado] += 1
      end
      resumo
    end

    def estatisticas(data: hoje)
      data = data_valida(data)
      {
        "participantes" => @participantes.size,
        "itens" => @metadados.size,
        "disponiveis" => @metadados.keys.count { |id| @catalogo.disponivel?(id) },
        "emprestados" => @ativos.size,
        "atrasados" => atrasados(data: data).size,
        "reservas" => @filas.values.sum(&:size),
        "eventos" => @historico.size
      }
    end

    # Visão agregada de disponibilidade sem identificar itens ou participantes.
    def resumo_categorias(data: hoje)
      data = data_valida(data)
      grupos = {}
      @metadados.each do |id, item|
        categoria = item.fetch("categoria")
        grupo = grupos[categoria] ||= {
          "categoria" => categoria.dup, "itens" => 0, "livres" => 0,
          "aguardando_retirada" => 0, "emprestados" => 0, "atrasados" => 0,
          "reservas" => 0
        }
        fila = @filas.fetch(id, [])
        grupo["itens"] += 1
        grupo["reservas"] += fila.size
        if @catalogo.disponivel?(id)
          grupo[fila.empty? ? "livres" : "aguardando_retirada"] += 1
        else
          grupo["emprestados"] += 1
          loan = @ativos.fetch(id)
          grupo["atrasados"] += 1 if Date.iso8601(loan.fetch("prazo")) < data
        end
      end
      grupos.keys.sort.map { |categoria| grupos.fetch(categoria) }
    end

    def exportar_csv(atrasados_em: nil, de: nil, ate: nil)
      emprestimos = if !de.nil? || !ate.nil?
                      raise ArgumentError, "combine de e ate, sem atrasados_em" if de.nil? || ate.nil? || !atrasados_em.nil?
                      vencendo(de: de, ate: ate)
                    elsif !atrasados_em.nil?
                      atrasados(data: atrasados_em)
                    else
                      emprestimos_ativos
                    end
      CSV.generate(headers: true) do |csv|
        csv << %w[item_id nome categoria participante_id retirada prazo renovacoes]
        emprestimos.each do |loan|
          item = @metadados.fetch(loan.fetch("item_id"))
          row = [loan.fetch("item_id"), item.fetch("nome"), item.fetch("categoria"),
                 loan.fetch("participante_id"), loan.fetch("retirada"),
                 loan.fetch("prazo"), loan.fetch("renovacoes")]
          csv << row.map { |value| csv_safe_cell(value) }
        end
      end
    end

    def snapshot
      {
        "versao" => 1,
        "participantes" => participantes,
        "itens" => @metadados.keys.sort.map { |id| copia(@metadados.fetch(id)) },
        "ativos" => emprestimos_ativos,
        "filas" => @filas.reject { |_id, fila| fila.empty? }.transform_values { |fila| copiar_ids(fila) },
        "historico" => historico
      }
    end

    def salvar(caminho)
      # Valide sem substituir o caminho informado pelo texto normalizado.
      texto_obrigatorio(caminho, "caminho", converter_utf8: false)
      bytes = JSON.pretty_generate(snapshot)
      self.class.send(:gravar_snapshot, bytes, caminho, substituir: true)
    end

    def self.carregar(caminho, hoje: -> { Date.today })
      desserializar(ler_snapshot(caminho), hoje: hoje)
    end

    # Validate the exact bytes before publishing a separate recovery copy.
    def self.criar_backup(origem, destino)
      bytes = ler_snapshot(origem)
      desserializar(bytes)
      gravar_snapshot(bytes, destino, substituir: false)
    end

    def self.ler_snapshot(caminho)
      mensagem = "indique um arquivo regular de dados, existente e sem link simbólico final"
      estado_inicial = File.lstat(caminho)
      raise ArgumentError, mensagem unless estado_inicial.file?
      flags = File::RDONLY | File::NONBLOCK
      flags |= File::NOFOLLOW if File.const_defined?(:NOFOLLOW)
      File.open(caminho, flags) do |arquivo|
        estado_aberto = arquivo.stat
        raise ArgumentError, mensagem unless estado_aberto.file?
        alterada = "origem alterada durante a leitura; tente novamente com o arquivo estável"
        raise ArgumentError, alterada, cause: nil unless identidade_snapshot(estado_aberto) == identidade_snapshot(estado_inicial)
        bytes = arquivo.binmode.read(MAX_SNAPSHOT_BYTES + 1) || "".b
        raise ArgumentError, "arquivo de dados excede 5 MiB" if bytes.bytesize > MAX_SNAPSHOT_BYTES

        estado_final = arquivo.stat
        estado_caminho = File.lstat(caminho)
        unless bytes.bytesize == estado_aberto.size && identidade_snapshot(estado_aberto) == identidade_snapshot(estado_final) &&
               identidade_snapshot(estado_final) == identidade_snapshot(estado_caminho)
          raise ArgumentError, alterada, cause: nil
        end
        bytes
      end
    rescue SystemCallError, IOError
      raise ArgumentError, mensagem, cause: nil
    end
    private_class_method :ler_snapshot

    def self.identidade_snapshot(estado)
      [estado.dev, estado.ino, estado.mode, estado.nlink, estado.size, estado.mtime, estado.ctime]
    end
    private_class_method :identidade_snapshot

    def self.gravar_snapshot(bytes, caminho, substituir:)
      raise ArgumentError, "arquivo de dados excede 5 MiB" if bytes.bytesize > MAX_SNAPSHOT_BYTES

      diretorio = File.dirname(File.expand_path(caminho))
      estado_anterior = verificar_destino_snapshot(caminho) if substituir
      Tempfile.create(["empresta-", ".json"], diretorio) do |arquivo|
        arquivo.binmode.write(bytes)
        arquivo.flush
        arquivo.fsync
        if substituir
          # A substituição de apenas um dos nomes do mesmo inode deixa
          # os outros nomes com os dados antigos. Confira antes de publicar.
          estado_atual = verificar_destino_snapshot(caminho)
          unless estado_atual == estado_anterior
            raise ArgumentError, "destino alterado durante a gravação; dados preservados", cause: nil
          end
          File.rename(arquivo.path, caminho)
        else
          File.link(arquivo.path, caminho)
        end
      end
      caminho
    rescue SystemCallError, IOError
      raise ArgumentError, "não foi possível gravar os dados: confira destino e permissões", cause: nil
    end
    private_class_method :gravar_snapshot

    def self.verificar_destino_snapshot(caminho)
      estado = File.lstat(caminho)
      raise ArgumentError, "destino deve ser arquivo regular, sem link simbólico final" unless estado.file?
      raise ArgumentError, "destino possui links físicos; use uma cópia independente" unless estado.nlink == 1

      [estado.dev, estado.ino, estado.size, estado.mtime, estado.ctime]
    rescue Errno::ENOENT
      nil # New snapshot.
    end
    private_class_method :verificar_destino_snapshot

    def self.desserializar(bytes, hoje: -> { Date.today })
      texto = bytes.dup.force_encoding(Encoding::UTF_8)
      raise ArgumentError, "arquivo de dados deve conter UTF-8 válido", cause: nil unless texto.valid_encoding?

      dados = JSON.parse(texto, object_class: BackupObject)
      # JSON escapes can produce lone surrogates even when the source bytes
      # are valid UTF-8. Check decoded keys and values before restoring records.
      raise ArgumentError, "arquivo de dados deve conter UTF-8 válido", cause: nil unless utf8_valido?(dados)
      raise ArgumentError, "formato de dados inválido" unless dados.is_a?(Hash) && dados["versao"] == 1
      %w[participantes itens ativos historico].each do |chave|
        registros = dados[chave]
        raise ArgumentError, "campo inválido: #{chave}" unless registros.is_a?(Array)

        registros.each_with_index do |registro, indice|
          unless registro.is_a?(Hash)
            raise ArgumentError, "registro inválido: #{chave}[#{indice}] deve ser um objeto"
          end
        end
      end
      raise ArgumentError, "filas inválidas" unless dados["filas"].is_a?(Hash)

      gestao = new(hoje: hoje)
      dados.fetch("participantes").each do |p|
        gestao.cadastrar_participante(p.fetch("id"), p.fetch("nome"), contato: p["contato"])
      end
      dados.fetch("itens").each do |i|
        gestao.cadastrar_item(i.fetch("id"), i.fetch("nome"), categoria: i.fetch("categoria"),
                             descricao: i["descricao"])
      end
      ativos_por_participante = Hash.new(0)
      dados.fetch("ativos").each do |loan|
        inicio = Date.iso8601(loan.fetch("retirada"))
        prazo = Date.iso8601(loan.fetch("prazo"))
        raise ArgumentError, "prazo inválido" if prazo < inicio
        item_id = loan.fetch("item_id")
        participante_id = loan.fetch("participante_id")
        renovacoes = loan.fetch("renovacoes")
        raise ArgumentError, "renovações inválidas" unless renovacoes.is_a?(Integer) && renovacoes.between?(0, MAX_RENOVACOES)
        periodos = renovacoes + 1
        unless (prazo - inicio).between?(periodos, periodos * MAX_DIAS_POR_PERIODO)
          raise ArgumentError, "prazo incompatível com a quantidade de renovações no backup"
        end
        raise ArgumentError, "empréstimo duplicado" if gestao.instance_variable_get(:@ativos).key?(item_id)
        gestao.send(:item!, item_id)
        participante = gestao.send(:participante!, participante_id)
        ativos_por_participante[participante_id] += 1
        if ativos_por_participante[participante_id] > MAX_EMPRESTIMOS
          raise ArgumentError, "limite de empréstimos ativos por participante excedido no backup"
        end
        gestao.catalogo.emprestar(item_id, pessoa: participante.fetch("nome"),
                                 data_emprestimo: inicio, prazo: prazo)
        gestao.instance_variable_get(:@ativos)[item_id] = {
          "item_id" => item_id, "participante_id" => participante_id,
          "retirada" => inicio.iso8601, "prazo" => prazo.iso8601,
          "renovacoes" => renovacoes
        }
      end
      gestao.send(:restaurar_filas, dados.fetch("filas"))
      eventos = dados.fetch("historico")
      unless eventos.all? { |e| e["sequencia"].is_a?(Integer) && e["tipo"].is_a?(String) } &&
             eventos.map { |e| e["sequencia"] } == (1..eventos.length).to_a
        raise ArgumentError, "histórico inválido"
      end
      gestao.instance_variable_set(:@historico, gestao.send(:copia, eventos))
      gestao.instance_variable_set(:@sequencia, eventos.length)
      gestao
    rescue KeyError, Date::Error, JSON::ParserError, TypeError
      # Parser and field exceptions can contain excerpts of the original backup.
      raise ArgumentError, "arquivo de dados inválido: verifique JSON e campos obrigatórios", cause: nil
    end

    def self.utf8_valido?(valor)
      case valor
      when String then valor.valid_encoding?
      when Array then valor.all? { |elemento| utf8_valido?(elemento) }
      when Hash then valor.all? { |chave, elemento| utf8_valido?(chave) && utf8_valido?(elemento) }
      else true
      end
    end
    private_class_method :utf8_valido?

    private_class_method :desserializar

    private

    def data_do_evento(evento)
      valor = evento["data"]
      Date.iso8601(valor) if valor.is_a?(String)
    rescue Date::Error
      nil # Backups antigos nem sempre têm datas interpretáveis.
    end

    def data_da_ultima_devolucao(item_id)
      ultima_data = nil
      @historico.each do |evento|
        next unless evento["item_id"] == item_id && evento["tipo"] == "devolvido"
        registrada = evento["data"]
        next unless registrada.is_a?(String)

        begin
          data = Date.iso8601(registrada)
          ultima_data = data if ultima_data.nil? || data > ultima_data
        rescue Date::Error
          # Backups antigos podem conter eventos sem uma data válida.
        end
      end
      ultima_data
    end

    def renovado_depois_de?(emprestimo, data)
      @historico.reverse_each do |evento|
        next unless evento["item_id"] == emprestimo.fetch("item_id")

        # Só interessam os eventos do empréstimo ativo.
        tipo = evento["tipo"]
        break if tipo == "emprestado" || tipo == "devolvido"
        next unless tipo == "renovado" && evento["participante_id"] == emprestimo.fetch("participante_id")

        registrada = evento["data"]
        next unless registrada.is_a?(String)

        begin
          return true if Date.iso8601(registrada) > data
        rescue ArgumentError
          # Backups antigos podem não ter datas válidas em todos os eventos.
        end
      end
      false
    end

    # Strings também são mutáveis; copiar só o array expõe a ordem da fila.
    def copiar_ids(fila)
      fila.map(&:dup)
    end

    def restaurar_filas(filas)
      # Após devolução, um item pode estar disponível e ainda ter fila.
      # A regra de reservar um item em uso vale para novas reservas, não para restaurar.
      filas.each do |item_id, fila|
        item!(item_id)
        raise ArgumentError, "fila inválida" unless fila.is_a?(Array) && fila.uniq == fila

        fila.each do |participante_id|
          participante!(participante_id)
          if @ativos[item_id]&.fetch("participante_id") == participante_id
            raise ArgumentError, "você já possui o item"
          end
        end
        @filas[item_id] = fila.dup unless fila.empty?
      end
    end

    # CSV quoting alone does not prevent formulas from executing in spreadsheet
    # software. Preserve raw JSON records and only escape risky CSV text cells.
    def csv_safe_cell(value)
      return value unless value.is_a?(String)

      value.match?(/\A[\s\p{Z}\p{Cf}\p{Cc}]*[=+\-@]/u) ? "'" + value : value
    end

    def hoje
      data_valida(@hoje.call)
    end

    def normalizar_busca(texto)
      texto.encode(Encoding::UTF_8).unicode_normalize(:nfd).downcase.gsub(/\p{M}/u, "")
    end

    def texto_obrigatorio(valor, campo, converter_utf8: true)
      raise ArgumentError, "#{campo} obrigatório" unless valor.is_a?(String)
      if converter_utf8
        raise ArgumentError, "#{campo} com codificação inválida" unless valor.valid_encoding?
        valor = valor.encode(Encoding::UTF_8)
      end
      texto = valor.strip
      raise ArgumentError, "#{campo} obrigatório" if texto.empty?
      raise ArgumentError, "#{campo} muito longo" if texto.length > 200
      texto
    rescue EncodingError
      raise ArgumentError, "#{campo} com codificação inválida"
    end

    def texto_opcional(valor, campo)
      return nil if valor.nil?
      texto_obrigatorio(valor, campo)
    end

    def data_valida(valor)
      raise ArgumentError, "data deve ser Date" unless valor.instance_of?(Date)
      valor
    end

    def dias_validos(valor)
      raise ArgumentError, "dias devem estar entre 1 e #{MAX_DIAS_POR_PERIODO}" unless valor.is_a?(Integer) && valor.between?(1, MAX_DIAS_POR_PERIODO)
      valor
    end

    def participante!(id)
      @participantes.fetch(id) { raise ArgumentError, "participante não encontrado" }
    end

    def item!(id)
      @metadados.fetch(id) { raise ArgumentError, "item não encontrado" }
    end

    def apresentar_item(id)
      copia(@metadados.fetch(id)).merge(
        "disponivel" => @catalogo.disponivel?(id),
        "reservas" => @filas.fetch(id, []).length
      )
    end

    def registrar(tipo, item_id: nil, participante_id: nil, data: nil)
      @sequencia += 1
      @historico << {
        "sequencia" => @sequencia, "tipo" => tipo,
        "item_id" => item_id, "participante_id" => participante_id,
        "data" => data&.iso8601
      }
    end

    def copia(valor)
      JSON.parse(JSON.generate(valor))
    end
  end
end
