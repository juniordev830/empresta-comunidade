# Desenvolvimento e validação — Empresta Comunidade

## Estado implementado

Biblioteca Ruby para empréstimos entre membros de uma comunidade; não há servidor ou interface. O escopo inicial abrange cadastro de itens e participantes, empréstimos, devoluções e consulta de atrasos. A gestão inclui reservas, renovações, relatórios e backup JSON local. Rails e PostgreSQL eram propostas iniciais, não dependências desta implementação.

## Estrutura relevante

`lib/empresta_comunidade.rb` (catálogo legado), `lib/empresta_comunidade/gestao.rb` (regras, consultas e persistência), `test/test_*.rb` (casos unitários, segurança CSV e exemplo).

## Como reproduzir verificações

Ruby 3.3, sem gems de produção adicionais; Python 3 para verificar o pacote de fontes. Na raiz do clone:

```sh
ruby -Ilib -Itest -e 'Dir["test/test_*.rb"].sort.each { |file| require_relative file }'
ruby examples/primeiro_emprestimo.rb
python3 scripts/test_candidate.py
```

O exemplo deve mostrar um atraso, a retirada pela primeira pessoa da fila e um empréstimo ativo após restaurar o backup. O exemplo não modifica arquivos do usuário.

Os exemplos devem usar entradas fictícias. Registrar explicitamente o que foi de fato executado no ambiente e comparar com o CI.

## Regressão prioritária

Testar entrega e devolução repetida, empréstimo de item indisponível, datas inconsistentes e identificação de registros. Conferir também que o backup com chaves JSON duplicadas, inclusive escapes Unicode equivalentes, é recusado sem revelar campos privados ou alterar o arquivo.
O salvamento diante de hard links deve falhar sem separar os aliases e sem
deixar temporários, inclusive se um link surgir durante a preparação. A cópia
de recuperação deve manter bytes exatos e inode independente. O teste do
pacote confirma duas gerações idênticas, reconstrução e regressões na
extração, permissões POSIX privadas desde a criação e rejeição de fontes
com hard links, sem modificar a origem. O coletor também recusa fonte
acima de 5 MiB (aceita exatamente o limite), substituição entre a
checagem e a abertura, crescimento durante leitura e mudança em fonte
já lida, inclusive durante a montagem do ZIP temporário. Testa também
interrupção sintética da escrita e limpeza sem expor ZIP parcial.
Esses testes confirmam a ausência de ZIP quando a coleta ou a montagem
detecta uma alteração; não afirmam proteção transacional contra
escritores arbitrários.

## Próximos limites a resolver

Não utilizar nomes reais de usuários em fixtures. A biblioteca mantém dados pessoais em JSON local; antes de qualquer implantação compartilhada, definir retenção, controle de acesso e persistência transacional. Não há sincronização de gravações simultâneas por processos.

## Revisão de contribuição

- [ ] Mudança melhora uma regra, teste ou integração real.
- [ ] Cenários de entrada, saída e erro estão documentados.
- [ ] Nada de dados pessoais, credenciais ou arquivos gerados versionados.
- [ ] PR separado antes de alterar a principal.

Filtros explícitos: rejeitar categoria falsa e tipo/item/participante inválidos no histórico, sem ampliar a consulta nem modificar dados. Omitir filtros com nil continua permitindo a listagem geral.

CSV por período: conferir limites inclusivos, cabeçalho vazio, proteção de células (incluindo prefixos de controle em identificadores preservados após restaurar o backup), recusa de datas ausentes/inválidas/invertidas ou filtros contraditórios e preservação do snapshot.

Resumo por categoria: confirmar partição dos itens entre livres, aguardando
retirada e emprestados. O número de atrasados não inclui vencimento no próprio
dia; reservas contam participantes na fila. Repetir em backup restaurado,
verificar que não há identificadores e que o snapshot permanece intacto.
