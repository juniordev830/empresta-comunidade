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

O destino deve ser novo. O ZIP usa lista explícita de fontes e documentação,
metadados fixos e manifesto SHA-256. O teste gera dois ZIPs idênticos, verifica
os hashes e executa um consumidor real em uma extração limpa. O consumidor
também mede salvar, carregar e fazer backup de 100, 1.000 e 3.000 empréstimos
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
são recusados; erros de I/O não expõem caminho. Não há criptografia,
serialização entre processos, ACL Windows garantida, nem garantia de
persistência do diretório diante de falhas de energia. Proteja também
relatórios CSV e cópias antigas.
