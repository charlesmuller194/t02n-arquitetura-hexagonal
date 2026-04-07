# Script para executar os testes do projeto Arquitetura Hexagonal
# Inclui: testes JUnit (mvnw test) + testes de requisicoes HTTP contra o servidor
# Uso: .\run-tests.ps1

$projectRoot = $PSScriptRoot
$baseUrl     = "http://localhost:8080"
$appPort     = 8080
$appPid      = $null
$totalTestes = 0
$totalFalhas = 0

Set-Location $projectRoot

# ---------------------------------------------------------------------------
# Funcoes auxiliares
# ---------------------------------------------------------------------------

function Write-Section($titulo) {
    Write-Host ""
    Write-Host "======================================================" -ForegroundColor Cyan
    Write-Host "  $titulo" -ForegroundColor Cyan
    Write-Host "======================================================" -ForegroundColor Cyan
}

function Assert-StatusCode($nomeTeste, $response, $expectedStatus) {
    $script:totalTestes++
    $actual = $response.StatusCode
    if ($actual -eq $expectedStatus) {
        Write-Host "  [OK] $nomeTeste (HTTP $actual)" -ForegroundColor Green
    } else {
        Write-Host "  [FALHA] $nomeTeste -> esperado HTTP $expectedStatus, recebido HTTP $actual" -ForegroundColor Red
        $script:totalFalhas++
    }
}

function Assert-BodyContains($nomeTeste, $body, $trecho) {
    $script:totalTestes++
    if ($body -match [regex]::Escape($trecho)) {
        Write-Host "  [OK] $nomeTeste (corpo contem '$trecho')" -ForegroundColor Green
    } else {
        Write-Host "  [FALHA] $nomeTeste -> corpo nao contem '$trecho'" -ForegroundColor Red
        Write-Host "          Corpo recebido: $body" -ForegroundColor DarkYellow
        $script:totalFalhas++
    }
}

function Invoke-Api($method, $path, $body) {
    $uri = "$baseUrl$path"
    $json = $body | ConvertTo-Json
    try {
        $response = Invoke-WebRequest -Uri $uri -Method $method `
            -ContentType "application/json" -Body $json `
            -UseBasicParsing -ErrorAction Stop
        return $response
    } catch [System.Net.WebException] {
        # Captura respostas 4xx/5xx sem lancar excecao
        return $_.Exception.Response | ForEach-Object {
            $reader = [System.IO.StreamReader]::new($_.GetResponseStream())
            $responseBody = $reader.ReadToEnd()
            $reader.Close()
            [PSCustomObject]@{
                StatusCode = [int]$_.StatusCode
                Content    = $responseBody
            }
        }
    }
}

function Wait-AppReady($tentativas = 20, $intervaloSeg = 3) {
    Write-Host "  Aguardando aplicacao subir..." -ForegroundColor DarkYellow
    for ($i = 1; $i -le $tentativas; $i++) {
        try {
            $r = Invoke-WebRequest -Uri "$baseUrl/actuator/health" `
                -UseBasicParsing -ErrorAction Stop
            if ($r.StatusCode -eq 200) {
                Write-Host "  Aplicacao pronta (tentativa $i)." -ForegroundColor Green
                return $true
            }
        } catch { }
        Start-Sleep -Seconds $intervaloSeg
    }
    Write-Host "  Timeout: aplicacao nao respondeu." -ForegroundColor Red
    return $false
}

# ---------------------------------------------------------------------------
# ETAPA 1 — Testes JUnit
# ---------------------------------------------------------------------------

Write-Section "ETAPA 1: Testes JUnit (mvnw test)"

& ".\mvnw.cmd" test

if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "  Testes JUnit falharam. Abortando." -ForegroundColor Red
    exit 1
}
Write-Host "  Testes JUnit: OK" -ForegroundColor Green

# ---------------------------------------------------------------------------
# ETAPA 2 — Subir o servidor
# ---------------------------------------------------------------------------

Write-Section "ETAPA 2: Iniciando servidor Spring Boot"

$appProcess = Start-Process -FilePath ".\mvnw.cmd" `
    -ArgumentList "spring-boot:run" `
    -PassThru -NoNewWindow

$appPid = $appProcess.Id
Write-Host "  Processo iniciado (PID $appPid)"

$pronto = Wait-AppReady
if (-not $pronto) {
    Stop-Process -Id $appPid -Force -ErrorAction SilentlyContinue
    exit 1
}

# ---------------------------------------------------------------------------
# ETAPA 3 — Testes HTTP
# ---------------------------------------------------------------------------

Write-Section "ETAPA 3: Testes de requisicoes HTTP - POST /pessoas"

# --- CENARIO 1: Cadastro valido ---
Write-Host ""
Write-Host "  [Cenario 1] Cadastro valido -> deve retornar 201" -ForegroundColor DarkCyan
$body = @{
    nomeCompleto    = "Maria Oliveira"
    cpf             = "12345678901"
    dataNascimento  = "15/06/1990"
    email           = "maria@email.com"
    telefone        = "11988887777"
}
$r = Invoke-Api "POST" "/pessoas" $body
Assert-StatusCode "Status 201 Created"    $r 201
Assert-BodyContains "Resposta contem UUID" $r.Content '"id"'
Assert-BodyContains "Nome retornado"       $r.Content "Maria Oliveira"

# --- CENARIO 2: Menor de idade ---
Write-Host ""
Write-Host "  [Cenario 2] Menor de idade -> deve retornar 400" -ForegroundColor DarkCyan
$body = @{
    nomeCompleto    = "Pedro Menor"
    cpf             = "98765432100"
    dataNascimento  = "01/01/2015"
    email           = "pedro@email.com"
    telefone        = "11977776666"
}
$r = Invoke-Api "POST" "/pessoas" $body
Assert-StatusCode "Status 400 Bad Request"     $r 400
Assert-BodyContains "Mensagem de maioridade"   $r.Content "18 anos"

# --- CENARIO 3: CPF com menos de 11 caracteres ---
Write-Host ""
Write-Host "  [Cenario 3] CPF invalido (menos de 11 digitos) -> deve retornar 400" -ForegroundColor DarkCyan
$body = @{
    nomeCompleto    = "Ana CPF Curto"
    cpf             = "12345"
    dataNascimento  = "10/03/1985"
    email           = "ana@email.com"
    telefone        = "11966665555"
}
$r = Invoke-Api "POST" "/pessoas" $body
Assert-StatusCode "Status 400 Bad Request" $r 400
Assert-BodyContains "Mensagem de CPF"      $r.Content "CPF"

# --- CENARIO 4: E-mail sem @ ---
Write-Host ""
Write-Host "  [Cenario 4] E-mail invalido (sem @) -> deve retornar 400" -ForegroundColor DarkCyan
$body = @{
    nomeCompleto    = "Carlos Email Ruim"
    cpf             = "11122233344"
    dataNascimento  = "22/07/1988"
    email           = "carlosemail.com"
    telefone        = "11955554444"
}
$r = Invoke-Api "POST" "/pessoas" $body
Assert-StatusCode "Status 400 Bad Request" $r 400
Assert-BodyContains "Mensagem de e-mail"   $r.Content "@"

# --- CENARIO 5: Telefone com tamanho errado ---
Write-Host ""
Write-Host "  [Cenario 5] Telefone invalido (menos de 11 digitos) -> deve retornar 400" -ForegroundColor DarkCyan
$body = @{
    nomeCompleto    = "Lucia Fone Ruim"
    cpf             = "55566677788"
    dataNascimento  = "05/11/1992"
    email           = "lucia@email.com"
    telefone        = "119"
}
$r = Invoke-Api "POST" "/pessoas" $body
Assert-StatusCode "Status 400 Bad Request"  $r 400
Assert-BodyContains "Mensagem de telefone"  $r.Content "telefone"

# ---------------------------------------------------------------------------
# ETAPA 4 — Encerrar servidor
# ---------------------------------------------------------------------------

Write-Section "ETAPA 4: Encerrando servidor"

Stop-Process -Id $appPid -Force -ErrorAction SilentlyContinue
Write-Host "  Servidor encerrado (PID $appPid)."

# ---------------------------------------------------------------------------
# Resultado final
# ---------------------------------------------------------------------------

Write-Section "RESULTADO FINAL"

$aprovados = $totalTestes - $totalFalhas
Write-Host "  Total de verificacoes : $totalTestes"
Write-Host "  Aprovadas             : $aprovados" -ForegroundColor Green
Write-Host "  Falhas                : $totalFalhas" -ForegroundColor $(if ($totalFalhas -gt 0) { "Red" } else { "Green" })
Write-Host ""

if ($totalFalhas -gt 0) {
    Write-Host "  STATUS: FALHA" -ForegroundColor Red
    exit 1
} else {
    Write-Host "  STATUS: TODOS OS TESTES PASSARAM" -ForegroundColor Green
    exit 0
}

