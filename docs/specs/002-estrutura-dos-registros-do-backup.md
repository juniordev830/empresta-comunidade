# Estrutura dos registros do backup

As listas de participantes, itens, empréstimos ativos e histórico devem
conter objetos JSON. Antes de recriar os registros, rejeitar uma lista com
entrada vazia, textual ou de outro tipo e informar o campo e o índice.
Usar o erro de entrada já adotado na restauração e preservar o backup linha
por linha. Backups completos continuam sendo carregados no mesmo formato.
