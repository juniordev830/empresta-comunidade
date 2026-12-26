# Identificadores nos filtros do histórico

- A auditoria por item ou participante ignora espaços nas pontas do
  identificador, assim como a consulta de empréstimos e da fila de espera.
- O filtro continua distinguindo caixa; IDs inexistentes não têm resultados.
  Tipos desconhecidos também não têm resultados. A ordem e o estado do catálogo permanecem iguais.
- Apenas nil omite um filtro. Tipo, item e participante, quando informados,
  precisam ser textos válidos; valores inválidos não ampliam a consulta.
- A busca por categoria também rejeita falso em vez de omitir o filtro.
