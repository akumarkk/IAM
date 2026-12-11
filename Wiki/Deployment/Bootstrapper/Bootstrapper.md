# Bootstrapper

## GitHub OIDC login fails with AADSTS700213

### Symptom

The `azure/login` step fails:

```
AADSTS700213: No matching federated identity record found for presented assertion subject
'repo:akumarkk@1234567/IAM@1234567890:environment:dev'.
```

### Cause

The repository uses **immutable subject claims**. GitHub then identifies the owner and repository by numeric ID, not only by name, in the OIDC token's subject.

Check the repository's setting:

```powershell
gh api repos/akumarkk/IAM/actions/oidc/customization/sub
```

```json
{
  "use_default": true,
  "use_immutable_subject": true,
  "sub_claim_prefix": "repo:akumarkk@1234567/IAM@1234567890"
}
```

Azure needs the federated credential's subject to match the token **exactly**. A credential created with the name-only format does not match:

| | Subject |
|---|---|
| Federated credential (wrong) | `repo:akumarkk/IAM:environment:dev` |
| Token from GitHub (correct) | `repo:akumarkk@1234567/IAM@1234567890:environment:dev` |

### Fix

Build the subject from the repository's `sub_claim_prefix` plus `:environment:<env>`, and add a federated credential with it to the deploy identity:

```powershell
az identity federated-credential create `
  --name "github-IAM-env-dev" `
  --identity-name "craft-ak-gh-oidc-tf-deploy" `
  --resource-group "rg-demo-akris" `
  --issuer "https://token.actions.githubusercontent.com" `
  --subject "repo:akumarkk@1234567/IAM@1234567890:environment:dev" `
  --audiences "api://AzureADTokenExchange"
```

Check that it was added:

```powershell
az identity federated-credential list `
  --identity-name "craft-ak-gh-oidc-tf-deploy" `
  --resource-group "rg-demo-akris" `
  --query "[].{name:name, subject:subject}" `
  -o table
```

Then re-run the failed workflow. A new credential can take a minute to take effect.

### Notes

- **Other environments:** use the same pattern for each GitHub environment, for example `repo:akumarkk@1234567/IAM@1234567890:environment:prod`.
- **Copy the subject from the error:** the AADSTS700213 message prints the exact subject GitHub sent. Copy it from there rather than typing it.
- **Why immutable subjects are safer:** if the repository is renamed, or deleted and re-created under the same name, Azure no longer trusts it.
