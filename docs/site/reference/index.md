# Reference

Every page here is generated from the repository's own sources before each build (`docs/scripts/generate.mjs`), so it
cannot drift from the code:

| Page | Generated from |
|---|---|
| [Configuration](./configuration.md) | `deploy/selfhosted.env.example` and `docs/reference-data.yml` |
| [REST API](./rest-api.md) | `spec/golden/openapi.json`, the OpenAPI document the server publishes |
| [Command line](./cli.md) | the usage text of `src/cli/self_hosted_cli.cr` and `docs/reference-data.yml` |
| [Error codes](./errors.md) | `frontend/docs/api-contract.md` and `src/handlers/licensed_gate.cr` |
| [Roles and permissions](./roles.md) | the `x-required-role` of every operation (`require_role` in `src/endpoints`) |
| [Feature matrix](./feature-matrix.md) | `docs/features.yml` and the scenarios of `script/sdk-conformance` |
| [Pro features index](./pro-index.md) | the code: the gateway routes that answer `402` and the routes registered only with a key |

The SDK worker contract every SDK implements is
[`templates/sdks/CONTRACT.md`](https://github.com/azutoolkit/joobqui/blob/master/templates/sdks/CONTRACT.md); the console's
API in prose is [`frontend/docs/api-contract.md`](https://github.com/azutoolkit/joobqui/blob/master/frontend/docs/api-contract.md).
