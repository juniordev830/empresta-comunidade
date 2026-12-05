# 001: preservar o limite de empréstimos na restauração

## Objetivo

Aplicar a mesma regra de no máximo três empréstimos ativos por
participante ao carregar um backup. Não reescrever o arquivo de origem.

## Aceitação

- Três empréstimos para a mesma pessoa continuam válidos; empréstimos
  de outra pessoa têm contagem independente.
- Um backup com excesso é rejeitado com mensagem legível, sem regravar
  a origem ou devolver um estado parcialmente carregado.
- Mantém o esquema original, histórico, reservas e contagem de renovações.
- A suíte usa dados fictícios para testar o limite pela API de restauração.
