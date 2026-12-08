# Usar o identificador validado nas consultas

O cadastro e as operações removem espaços nas pontas dos identificadores.
A fila de espera e os empréstimos por participante devem consultar o mesmo ID.

- `lista_espera(" item ")` devolve a mesma fila de `lista_espera("item")`.
- `emprestimos_de(" pessoa ")` devolve os mesmos empréstimos e prazos.
- A consulta continua distinguindo maiúsculas e minúsculas, rejeita IDs
  desconhecidos e não grava estado nem eventos. A ordem FIFO não muda.

Verificação: suíte Minitest, usando pessoas e itens fictícios.
