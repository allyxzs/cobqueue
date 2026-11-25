# Contribuindo

Use `make` para compilar e `make test` para verificar os contratos de recuperação. Separe políticas de fila em COBOL das adaptações de SQLite/POSIX em C.

Mudanças em estados, checkpoint, reserva, tentativas ou schema precisam de testes que provoquem falhas reais e verifiquem os efeitos persistidos. Ao alterar o schema, introduza uma migração explícita; não reutilize silenciosamente a versão existente.

Não adicione dados reais, bancos de execução, credenciais ou chaves de exemplo. Casos de teste devem usar bancos temporários e entradas sintéticas sem formato de tokens de serviços.

Para atualizar as imagens do README, instale Pillow e as fontes DejaVu Sans/Mono e execute `make assets`. O script executa a CLI em um banco temporário e renderiza a saída; não altera filas de usuário.
