$envFile = Join-Path $PSScriptRoot '..\.env'
$line = Get-Content $envFile | Where-Object { $_ -match '^\s*(export\s+)?PAT\s*=' } | Select-Object -First 1
$value = ($line -replace '^\s*(export\s+)?PAT\s*=\s*', '').Trim().Trim('"').Trim("'")
$env:JIRA_PERSONAL_TOKEN = $value
$env:JIRA_URL = 'https://jira.devops.va.gov'
$env:READ_ONLY_MODE = 'false'
uvx mcp-atlassian
