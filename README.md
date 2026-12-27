# CorBot installer

Installs CorBot by TREND ai on a Windows 11 Pro or Enterprise computer.

Open **PowerShell as administrator** and run:

```powershell
irm https://raw.githubusercontent.com/trend-ai-sd/corbot-install/v1.0.0/install.ps1 | iex
```

You need a license key from TREND ai (`CB-XXXXX-XXXXX-XXXXX-XXXXX`). The installer checks the computer, asks for the
key, installs WSL2 and Ubuntu 24.04 (Windows may restart once; it continues by itself after you sign in), downloads
the signed CorBot release and starts it. Running the same line again is safe: finished steps are skipped.

| File | sha256 |
|---|---|
| `install.ps1` | `aee5278580c59c993461fcb572eb0ee12f532fa36fac612968d2145d7566ee86` |
| `corbot-helper.mjs` | `e65ddb880bca21938c1283e97637c878f077b1c9f5074c82733a285c69d65e2c` |

To check a downloaded copy: `Get-FileHash .\install.ps1 -Algorithm SHA256`.

Error codes (Arabic): see the guide TREND ai sent with your license key. Support: TREND ai.
