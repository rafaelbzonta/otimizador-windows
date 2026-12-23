# Otimizador do Windows

![Versão](https://img.shields.io/badge/vers%C3%A3o-1.0.0-blue)
![Licença](https://img.shields.io/badge/licen%C3%A7a-MIT-green)
![Plataforma](https://img.shields.io/badge/plataforma-Windows%2010-lightgrey)

Programa em PowerShell, com menu em português, para limpar, ajustar e verificar a segurança do Windows. Pede confirmação antes de apagar arquivos ou desativar serviços e guarda backup dos ajustes que podem ser desfeitos.

**Autor:** rafaelbzonta · **Versão:** 1.0.0

## Recursos

| Opção | O que faz | Administrador |
|---|---|---|
| 1 | Mostra memória, discos e programas mais pesados | Não |
| 2 | Limpa arquivos temporários com mais de 7 dias | Não |
| 3 | Limpa temporários do Windows e o cache do Windows Update | Sim |
| 4 | Esvazia a Lixeira | Não |
| 5 | Lista programas que abrem com o Windows | Não |
| 6 e 7 | Ativa ou desfaz o modo desempenho | Não |
| 8 | Otimiza SSDs (TRIM) | Sim |
| 9 | Remove componentes antigos do Windows | Sim |
| 10 | Desativa ou reativa serviços dispensáveis e com risco | Sim |
| 11 | Detecta serviços novos e verifica assinaturas | Não |
| 12 | Firewall: portas abertas, backup, restauração e reset | Sim |

## Requisitos

- Windows 10 (desenvolvido e testado na versão 22H2)
- Windows PowerShell 5.1, que já vem com o Windows

## Como usar

1. Baixe o projeto em **Code > Download ZIP** e extraia em uma pasta sua.
2. Abra o arquivo `Otimizador.bat`.
3. Escolha uma opção do menu.

O Windows pode mostrar um aviso de segurança, porque o programa não tem assinatura digital. Leia o código antes de executar.

## Segurança e limites

- Arquivos apagados pela limpeza **não vão para a Lixeira**.
- Serviços essenciais do Windows, Defender, firewall e Hyper-V não podem ser desativados pelo programa.
- O reset do firewall apaga regras personalizadas. Um backup é salvo antes.
- A verificação de serviços ajuda a encontrar suspeitos, mas não substitui um antivírus.

## Arquivos criados pelo programa

Ficam na mesma pasta e contêm dados do seu computador. **Não os publique.** O `.gitignore` já os exclui do Git, mas não protege envios feitos pelo site do GitHub.

| Arquivo | Para que serve |
|---|---|
| `backup-ajustes.json` | Desfazer o modo desempenho |
| `backup-servicos.json` | Reativar serviços |
| `servicos-conhecidos.json` | Detectar serviços novos |
| `backup-firewall/` | Restaurar as regras do firewall |

## Testes

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Testes.ps1
```

Os testes usam dados simulados e não alteram o Windows.

## Histórico e licença

As mudanças de cada versão estão no [CHANGELOG](CHANGELOG.md). Distribuído sob a [licença MIT](LICENSE), sem garantia.
