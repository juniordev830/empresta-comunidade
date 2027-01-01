# Candidato interno de fontes 0.1.1

Biblioteca Ruby 3.3, local, sem servidor. Usa CSV, Date, JSON e Tempfile
distribuídos com Ruby 3.3; requer um ambiente Ruby que os forneça. Não há
licença autoral declarada, portanto este pacote não autoriza redistribuição.
Não inclui interpretador, dependências instaladas, binários nem dados reais.

Com Python 3 e Ruby 3.3 previamente instalados, na raiz do clone:

```sh
python3 scripts/package_candidate.py empresta-comunidade-0.1.1.zip
python3 scripts/test_candidate.py
```

O destino deve ser novo. O ZIP usa lista explícita de fontes, documentação,
testes e scripts de empacotamento, metadados fixos e manifesto SHA-256. O
arquivo temporário é criado privadamente (0600 ou mais restrito em POSIX),
sincronizado e validado por lista de membros e CRC antes da publicação
exclusiva por hard link na pasta de destino. Falhas removem o temporário;
o filesystem deve oferecer hard links e a pasta deve ser confiável. Os
arquivos fonte devem ser regulares, sem links simbólicos ou múltiplos links
físicos. Cada fonte tem limite de 5 MiB, inclusive durante a leitura.
Antes de criar o ZIP, o coletor compara identidade, modo, número de links,
tamanho, mtime e ctime no caminho e no descritor, e verifica novamente
todas as fontes já coletadas antes e depois da montagem temporária. Alterações detectadas cancelam a criação
do pacote; isso reduz o risco de misturar revisões durante uma edição,
mas não equivale a um snapshot atômico. Use um checkout estável, sem
editores ou processos que alterem as fontes. A proteção por ACL no
Windows depende do ambiente consumidor.
O teste gera dois ZIPs idênticos, verifica os hashes, reconstrói o pacote
a partir da extração limpa e executa a suíte completa e um consumidor real.
O consumidor também mede salvar, carregar e fazer backup de 100, 1.000 e 3.000 empréstimos
fictícios (cinco amostras após aquecimento, sem incluir cadastro no tempo
medido). Não é uma garantia de desempenho em produção.

## Recuperação e reversão

`Gestao.criar_backup(origem, destino)` copia bytes exatos de um snapshot v1
validado sem substituir destino (requer hard link na pasta de destino).
A origem nunca é modificada. Para recuperar, chame `Gestao.carregar(destino)`
e use outro caminho para salvamentos. Mantenha uma cópia independente e
o código anterior para reversão; o formato v1 é preservado. O limite de
5 MiB aplica-se a novas gravações e leituras; estados maiores exigem revisão
antes de migrar para esta versão.

Novos arquivos usam Tempfile privado e sincronizado antes de publicação.
Use pastas locais confiáveis, com permissões já verificadas; não confie em
diretórios ancestrais hostis. Links simbólicos finais e objetos não regulares
são recusados; o salvamento rejeita destinos com múltiplos links físicos antes
de preparar o temporário e de publicar. Isso evita divergência entre nomes
estáveis que referenciam o mesmo snapshot; a checagem não é atômica com
a substituição. O salvamento também compara a identidade e os metadados
do destino observados antes e depois da preparação do temporário, recusando
mudanças detectadas (inclusive criação, remoção ou substituição). Não há
trava, proteção contra corridas após a última checagem nem detecção de
alterações anteriores ao início do salvamento. Leitura e backup de arquivos com links físicos permanecem
disponíveis para recuperação. A leitura compara dispositivo, inode, modo, quantidade de links, tamanho, mtime e ctime antes da abertura, no descritor antes/depois da leitura e no caminho final. Alterações detectadas interrompem leitura ou backup antes de publicar uma cópia; não há garantia de snapshot atômico contra escritores externos. Erros de I/O não expõem caminho. Não há criptografia,
serialização entre processos, ACL Windows garantida, nem garantia de
persistência do diretório diante de falhas de energia. Proteja também
relatórios CSV e cópias antigas.
