# Empresta Comunidade

**Navegação** · [Recursos implementados](#recursos-implementados) · [Requisitos e testes](#requisitos-e-testes) · [Exemplo completo](#exemplo-completo) · [Código e estudo](docs/ENGENHARIA_REVERSA.md)

Aplicação local em Ruby para organizar o empréstimo comunitário de livros,
ferramentas e equipamentos. **Sem servidor, contas externas ou dependências de produção.**

## Recursos implementados

- Catálogo legado `Catalogo` preservado (API `cadastrar`, `emprestar`, `devolver` e `disponivel?`).
- Participantes com identificador único, nome e contato opcional.
- Itens categorizados, descrições e busca por texto/disponibilidade. A busca aceita
  `CAMERA` para encontrar `Câmera`, sem mudar o ID, nome ou descrição cadastrados.
- Empréstimos com prazo configurável (1 a 90 dias), limite de três por participante.
- Atrasos calculados por dia, sem considerar o próprio vencimento como atraso.
- Renovações limitadas a duas, bloqueadas após o vencimento ou diante de reservas.
- Lista de espera FIFO, cancelamento e prioridade de quem reservou primeiro.
- Histórico auditável, indicadores operacionais e exportação CSV com proteção contra células interpretadas como fórmulas.
- Persistência JSON local com escrita por arquivo temporário e restauração validada.
  Prazos incompatíveis com o número de renovações são rejeitados: cada
  período, inicial ou renovado, contribui de 1 a 90 dias.
  Registros incompletos que não sejam objetos mostram o campo e o índice, sem modificar o backup.
  Backups acima do limite de três empréstimos ativos por participante são
  rejeitados sem gravação. Veja a [especificação](docs/specs/001-limite-na-restauracao.md).

## Arquitetura e fluxo de dados

<!-- mapa-arquitetura: referencia-2026-12-17 -->
```mermaid
flowchart TD
    subgraph MAPA["Fluxo do projeto"]
        subgraph entry["Uso local em Ruby"]
            app("Exemplo de empréstimo<br/>examples/primeiro_emprestimo.rb")
        end
        subgraph domain["Regras de empréstimo"]
            manager("Validação de participantes, prazos, reservas e histórico<br/>lib/empresta_comunidade/gestao.rb")
            catalog("Catálogo e disponibilidade<br/>lib/empresta_comunidade.rb")
            reports("Consultas, carga por categoria, movimentações, renovações e CSV<br/>gestao.rb · resumo_categorias / resumo_movimentacoes / resumo_renovacoes / exportar_csv")
            manager -->|"coordena itens"| catalog
            manager -->|"consulta sem alterar"| reports
        end
        subgraph persistence["Backup local"]
            codec("JSON UTF-8 validado, verifica origem e destino<br/>gestao.rb · salvar / carregar / criar_backup")
            file("Arquivo de backup<br/>JSON no caminho escolhido")
            codec -->|"grava e lê"| file
        end
        subgraph build["Candidato interno de fontes"]
            sources("Fontes, exemplos, documentação e testes<br/>lista explícita")
            pack("Coleta limitada, ZIP temporário validado e rechecagem<br/>scripts/package_candidate.py")
            candidate("ZIP reproduzível + SHA-256")
            sources -->|"lê e verifica"| pack
            pack -->|"publica exclusivamente se estáveis"| candidate
        end
        app -->|"registra e devolve"| manager
        app -.->|"salva ou restaura sob pedido"| codec
        codec -->|"reinstancia estado validado"| manager
    end

    classDef driver fill:#DCEBFA,stroke:#54779D,color:#172B41,rx:8px,ry:8px
    classDef rules fill:#DDF0E5,stroke:#51846D,color:#183A2B,rx:8px,ry:8px
    classDef files fill:#FBE8D7,stroke:#A37549,color:#462E1B,rx:8px,ry:8px
    class app driver
    class manager,catalog,reports rules
    class codec,file,sources,candidate files
    class pack rules
    style entry fill:#F1F6FD,stroke:#54779D,color:#172B41,rx:12px,ry:12px
    style domain fill:#EFF8F2,stroke:#51846D,color:#183A2B,rx:12px,ry:12px
    style persistence fill:#FFF6ED,stroke:#A37549,color:#462E1B,rx:12px,ry:12px
    style build fill:#F1F6FD,stroke:#54779D,color:#172B41,rx:12px,ry:12px
    style MAPA fill:#e4e8fb,stroke:#9b8cba,color:#232642,rx:14,ry:14
    linkStyle default stroke:#51466e,stroke-width:2px
```

A [gestão](lib/empresta_comunidade/gestao.rb) coordena o
[catálogo](lib/empresta_comunidade.rb) e mantém participantes, filas e
histórico em memória. O JSON só é gravado quando o chamador solicita
`salvar`; `carregar` valida o arquivo sem reescrevê-lo. As consultas e
a exportação CSV não alteram o estado.

### Movimentações por período

```ruby
p gestao.resumo_movimentacoes(de: Date.new(2026, 11, 8), ate: Date.new(2026, 11, 16))
```

A consulta conta retiradas, renovações e devoluções pelos dias registrados,
em ordem cronológica, com início e fim inclusivos. Dias sem movimentações
não aparecem. Reservas e cadastros não entram nessa contagem; eventos
legados sem data interpretável também são ignorados. Não retorna nomes,
identificadores ou outros detalhes individuais e não altera o estado.
Contagens de períodos pequenos ainda podem ser sensíveis. Não reconstrói
o estoque em uma data passada.

### Panorama de renovações

`gestao.resumo_renovacoes(data: Date.new(2026, 11, 8))` retorna total e
contagens exclusivas dos empréstimos ativos atuais. Cada registro entra na
primeira condição aplicável: retirada futura, vencido, limite de renovações,
reserva pendente ou elegível pelas regras consultadas. O dia do vencimento
ainda é elegível se não houver outro impedimento. Não identifica pessoas,
não executa renovações e não reconstrói o estado em data passada. A contagem
não garante anonimização nem que uma renovação futura será autorizada.

## Requisitos e testes

Ruby 3.3, biblioteca padrão (Minitest, CSV, JSON, Date e Tempfile).
Não é necessário instalar gems adicionais.

```sh
ruby -Ilib -Itest -e 'Dir["test/test_*.rb"].sort.each { |file| require_relative file }'
```

O GitHub Actions executa verificação de sintaxe e toda a suíte de testes a cada push e PR.

## Exemplo completo

Na raiz do clone, execute o [exemplo com dados fictícios](examples/primeiro_emprestimo.rb):

```sh
ruby examples/primeiro_emprestimo.rb
```

Ana devolve a furadeira em atraso e Bia, a primeira da fila, pode
retirá-la. A saída mostra um atraso antes da devolução e um empréstimo
ativo após restaurar o backup, com o registro de Bia no CSV. O backup é
criado em um diretório temporário, removido ao terminar; nenhum
`estado.json` da pasta atual é lido ou alterado.

## Exportação segura para planilhas

`Gestao#exportar_csv` gera um CSV de empréstimos ativos em memória. Além do
escaping padrão de aspas e delimitadores, valores de texto iniciados por
`=`, `+`, `-` ou `@` (inclusive após espaços, caracteres de formato Unicode
ou caracteres de controle C0/C1 e DEL) são prefixados com apóstrofo para reduzir o risco de execução de
fórmulas ao abrir o arquivo em planilhas.

A proteção é aplicada **somente à saída CSV**: os IDs, nomes e demais campos
no catálogo, histórico e JSON salvo continuam com os valores originais. Testes
cobrem conteúdo suspeito, espaços e controles Unicode em IDs legados,
células legítimas, restauração do backup e exportação vazia. O CSV não
substitui a importação como texto ou a revisão antes de abrir dados não confiáveis.

Para exportar apenas os empréstimos ativos que já venceram em uma data,
use `gestao.exportar_csv(atrasados_em: Date.new(2026, 11, 16))`.
O vencimento no próprio dia não conta como atraso. A opção preserva as
colunas, a ordem por prazo e ID e a proteção de células, sem mudar o estado.
Sem resultados, a exportação contém apenas o cabeçalho.

Para preparar um relatório de devoluções previstas em um período, use
`gestao.exportar_csv(de: Date.new(2026, 11, 16), ate: Date.new(2026, 11, 30))`.
O intervalo é inclusivo e seleciona os prazos dos empréstimos ainda ativos,
na mesma ordem de `vencendo`. Informe as duas datas, sem combinar com
`atrasados_em`. Um intervalo inválido é recusado antes de gerar a saída;
a exportação geral e a proteção de fórmulas permanecem inalteradas.

Guarde relatórios de empréstimos em local privado, pois os dados podem indicar
quem está com cada item.

Para compartilhar a carga de devoluções atrasadas, use
`gestao.resumo_atrasos(data: Date.new(2026, 11, 16))`. A consulta somente
agrupa empréstimos ativos já vencidos por prazo, do mais antigo ao mais
recente, com `prazo`, `dias_atraso` e `quantidade`. Não inclui nomes nem
identificadores de participantes ou itens e não altera empréstimos ou filas.
Sem atrasos, retorna uma lista vazia.

### Capacidade por categoria

`gestao.resumo_categorias(data: Date.new(2026, 11, 16))` agrega somente
categorias presentes no catálogo, em ordem alfabética. Cada linha contém
`categoria`, `itens`, `livres`, `aguardando_retirada`, `emprestados`,
`atrasados` e `reservas`. Itens fisicamente devolvidos com fila ainda
não estão livres para qualquer participante; aguardam o primeiro da fila.
A soma de livres, aguardando retirada e emprestados corresponde aos itens;
atrasados são um subconjunto de emprestados (prazo anterior à data de referência).
Reservas contam pessoas na fila, não itens. Catálogo vazio retorna uma lista
vazia. A consulta não altera o estado, não inclui identificadores nem contatos
e funciona após restaurar um backup. Trata-se da situação atual, não de uma
reconstituição histórica; contagens pequenas ainda podem permitir inferências.

### Visão das filas

`gestao.resumo_filas` lista os IDs dos itens com espera, o número de reservas
e se o item já pode ser retirado pela primeira pessoa da fila.
A consulta não inclui nomes, contatos ou IDs de participantes,
não muda o estado e mantém a mesma ordem por ID após restaurar o backup.

## Contratos e regras

`Gestao` é uma camada opcional sobre o catálogo original. IDs são strings não vazias
de até 200 caracteres. Datas de operação são instâncias `Date`. O empréstimo
só pode ser feito se o item estiver disponível e, havendo fila, se o solicitante
for o primeiro. A devolução não permite data anterior à retirada ou a uma
renovação registrada no empréstimo ativo. Uma nova retirada pode ocorrer no
mesmo dia da devolução com a data mais recente do item, mas não antes dela,
para não sobrepor empréstimos no histórico. A regra continua valendo após
recarregar o JSON. As consultas
retornam cópias dos registros, inclusive dos identificadores da fila de espera.
Editar a lista retornada não muda sua ordem nem altera o próximo empréstimo.

Filtros de categoria e histórico explicitamente inválidos não são tratados como ausência de filtro: apenas `nil` omite o filtro. Tipos e identificadores do histórico devem ser textos não vazios, com até 200 caracteres, e são consultados sem espaços nas pontas. Valores válidos desconhecidos continuam sem resultados.

As consultas de empréstimos por participante e de fila de espera ignoram
espaços nas pontas do ID, como o cadastro. O ID continua distinguindo
maiúsculas de minúsculas. Veja os
[critérios](docs/specs/002-identificadores-nas-consultas.md).

Textos do catálogo e dos participantes são convertidos para UTF-8 sem substituição de caracteres. Se a codificação for inválida, o cadastro é recusado antes de alterar o catálogo ou o histórico. O nome normalizado do participante também deve estar livre de caracteres de controle, conforme exige o catálogo legado ao emprestar. A restauração recusa um backup com esse nome inválido; os bytes originais são preservados. Corrija o nome em uma cópia antes de restaurar.

O JSON salvo contém dados dos participantes, catálogo, empréstimos, reservas
e eventos. **Não salve contatos reais em repositórios públicos.** Adicione
`estado.json` ao `.gitignore` de sua instalação ou armazene-o fora do repositório.
Falhas de leitura de JSON ou de campos obrigatórios retornam diagnóstico genérico, sem reproduzir o trecho recebido. Bytes UTF-8 inválidos e caracteres Unicode inválidos resultantes de escapes JSON (inclusive substitutos isolados nos eventos) são recusados sem publicar uma cópia; o arquivo original permanece intacto. Chaves JSON duplicadas (inclusive em objetos internos ou escritas com escapes Unicode equivalentes) são recusadas antes da restauração, em vez de descartar silenciosamente o primeiro valor.
A restauração não grava o arquivo original. Salvar usa o caminho informado
sem remover espaços nas pontas, assim como a leitura e a cópia; o sistema
de arquivos determina os nomes válidos. Salvar substitui o destino regular
com um único link físico. Um destino com dois ou mais hard links é recusado
para evitar que a substituição deixe outro nome apontando para dados antigos.
Leitura e backup independente desses arquivos continuam possíveis. Ambos comparam identidade e metadados da origem antes da abertura, no descritor antes/depois da leitura e no caminho final; recusam alterações detectadas antes de restaurar ou publicar uma cópia. Não garantem snapshot atômico contra escritores externos.
Durante a preparação do temporário, salvar compara novamente a identidade e
os metadados do destino (dispositivo, inode, tamanho, mtime e ctime). Se o
arquivo tiver sido modificado, substituído, criado ou removido, a gravação
é recusada quando a mudança é detectada. Não há trava entre processos,
detecção de estado carregado anteriormente já desatualizado nem garantia
entre a última checagem e a troca final. Mantenha cópias separadas e evite
salvar o mesmo arquivo por dois processos.
O método `Gestao.criar_backup(origem, destino)` valida os bytes e publica uma
cópia exclusiva sem sobrescrever a origem ou um destino existente. Snapshots
novos e leituras têm limite de 5 MiB; links simbólicos finais e arquivos não
regulares são recusados. Use diretórios confiáveis: a checagem de links não
é atômica com a substituição e não protege contra alterações adversariais.
O sistema não implementa autenticação, sincronização multiusuário ou criptografia
dos arquivos locais. Para produção, planeje controle de acesso, backup e
persistência transacional.

Para planejar devoluções, use `gestao.vencendo(de: Date.new(2026, 11, 8), ate: Date.new(2026, 11, 15))`. A consulta só retorna empréstimos ativos com prazo no intervalo inclusivo, ordenados por prazo e ID do item, sem alterar empréstimos, filas ou histórico.

Para compartilhar apenas a quantidade de devoluções previstas por dia, sem
expor itens nem participantes, use:

```ruby
p gestao.resumo_vencimentos(de: Date.new(2026, 11, 16), ate: Date.new(2026, 11, 30))
# No exemplo completo: [{"prazo"=>"2026-11-30", "quantidade"=>1}]
```

O intervalo também é inclusivo. O resumo lista apenas dias com vencimentos
ativos, em ordem de prazo, e não altera os empréstimos ou o histórico.


## Evolução e compatibilidade

A API original de `Catalogo` continua utilizável sem `Gestao`. O código de aplicação e os testes estão separados em
`lib/empresta_comunidade/gestao.rb` e `test/test_gestao.rb`.

## Privacidade e configuração

Usar dados fictícios nos exemplos e manter senhas, tokens, arquivos pessoais e credenciais fora do controle de versão.

## Licença

Ainda não definida.

## Documentação para manutenção

O [guia de validação](docs/GUIA_DE_VALIDACAO.md) contém testes de regressão, pontos críticos e critérios para revisar a próxima alteração.

O catálogo legado `Catalogo` agora limita IDs, descrições e nomes de pessoas a 200 caracteres, sem caracteres de controle. Também limita o armazenamento em memória a 5.000 itens; tentativas rejeitadas não alteram disponibilidades ou empréstimos.

Um item devolvido ainda pode ter uma fila de espera. Ao salvar e reabrir o estado, essa fila mantém a mesma ordem, e somente o primeiro participante pode retirar o item.

## Código e roteiro de estudo

Como impediria que o mesmo exemplar aparecesse emprestado a duas pessoas? O [guia de engenharia reversa](docs/ENGENHARIA_REVERSA.md) reúne o mapa dos módulos e uma pergunta técnica baseada no projeto.

Mantido por [João Junior](https://github.com/juniordev830).

Para revisar eventos de um período, use `gestao.historico(de: Date.new(2026, 11, 8), ate: Date.new(2026, 11, 15))`. Os limites são inclusivos e opcionais. Quando houver limite, eventos sem data válida não entram no resultado. Pode combinar com tipo, item ou participante; a consulta preserva a ordem e não altera o histórico.

## Candidato interno versionado

Veja o [guia do candidato 0.1.1](docs/CANDIDATO.md) para gerar o ZIP reproduzível, testar o consumidor extraído, medir desempenho e recuperar dados. O coletor limita cada fonte a 5 MiB e recusa alterações detectadas durante a coleta e a montagem, valida o ZIP temporário e publica exclusivamente por hard link no destino, sem expor artefato parcial. Não garante um snapshot atômico de um checkout em edição. A licença autoral permanece pendente.
