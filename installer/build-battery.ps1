# Compila o leitor de bateria de periféricos sem fio (Battery Hub, GPL-3.0) a partir de um commit revisado do nosso
# fork, github.com/igoredm/Wireless-Device-Battery-Monitor, branch "pitwall".
# Resultado em tools\battery\ (empacotado pelo instalador como programa separado, com licença e código-fonte).
#
# Desde a 1.5 é a versão em Rust do ferloom (hoje v2.1), que reescreveu o Battery Hub original do krisgfx9. O branch
# "pitwall" do fork tem só dois acréscimos nossos (veja PITWALL-CHANGES.diff no zip de código-fonte):
#   * src/bin/json.rs: "batteryhub-json", uma leitura de todos os aparelhos em JSON (mesmos campos do --json antigo)
#     e sai; sem janela, sem bandeja, sem atualizador. É o único executável que compilamos;
#   * src/drivers/aula_infortech.rs: mouses AULA nos receptores 38A6 (Kunlun X5, L9, SC880, SC900 V2...).
# Revisão do caminho que entra nesse exe (leitura dos aparelhos, HID, Bluetooth/BLE, drivers): só fala com os
# aparelhos locais (sockets só Bluetooth RFCOMM) e lê o cartão do Phone Link para a bateria do celular; não grava no
# registro, não abre processos e não acessa a internet. Ainda assim o binário final e o código são conferidos abaixo.
# A versão em Rust fala direto com os headsets, então o HeadsetControl deixou de ser necessário.
#
# Requer git e Rust (rustup, toolchain >= 1.99).
param(
    [string]$Commit = "dac82a464317ce3a25b289660934327791af47e0",
    # Hash da árvore de arquivos do commit revisado: garante o mesmo código, venha de onde vier
    [string]$Tree = "a6cee0471b252967bf01faa83cb66c0528868120",
    # Commit do ferloom em que o branch "pitwall" se baseia (tag v2.1): o diff das nossas mudanças sai daqui
    [string]$Base = "13f2ac8d866740197468b0e567725ff9840515d7",
    [string]$Repo = "https://github.com/igoredm/Wireless-Device-Battery-Monitor.git"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root "tools\battery"
$work = Join-Path $env:TEMP "pitwall-battery-build"

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    $cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
    if (-not (Test-Path (Join-Path $cargoBin "cargo.exe"))) { throw "Rust não encontrado: winget install Rustlang.Rustup" }
    $env:PATH = "$cargoBin;$env:PATH"
}

Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
Push-Location $work
try {
    git init -q
    git fetch -q --depth 2 $Repo $Commit
    if ($LASTEXITCODE) { throw "commit $Commit não encontrado em $Repo" }
    git checkout -q FETCH_HEAD
    if ($LASTEXITCODE) { throw "checkout de $Commit falhou" }
    if ((git rev-parse "HEAD^{tree}") -ne $Tree) { throw "o código do commit $Commit não é o revisado" }
    if ((git rev-parse "HEAD~1") -ne $Base) { throw "o commit $Commit não está logo acima da base $Base" }

    # --locked: as dependências ficam nas versões do Cargo.lock revisado. No exe só entra a família windows-* (Microsoft);
    # proc-macro2/quote/syn (macros do windows) e embed-resource/cc/toml (ícone e versão) só rodam na compilação.
    cargo build --release --locked --bin batteryhub-json
    if ($LASTEXITCODE) { throw "cargo build falhou" }
    $exe = Join-Path $work "target\release\batteryhub-json.exe"

    # Conferência no binário final: nenhuma DLL de rede importada. A exceção é o ws2_32 (Winsock), que desde a v2.0 do
    # Battery Hub faz conexões Bluetooth RFCOMM com alguns fones (Sony, Soundcore, Galaxy Buds...): dele só valem as
    # funções básicas de socket, sem nenhuma de resolver nomes, e todo socket() do código tem que ser AF_BTH.
    $imports = @{}
    $cur = $null
    $objdump = Get-Command objdump -ErrorAction SilentlyContinue
    if ($objdump) {
        foreach ($line in (& objdump -p $exe)) {
            if ($line -match "DLL Name: (\S+)") { $cur = $Matches[1].ToLower(); $imports[$cur] = @() }
            elseif ($cur -and $line -match "^\s+[0-9a-f]+\s+(?:<none>|\d+)\s+[0-9a-f]+\s+(\S+)\s*$") { $imports[$cur] += $Matches[1] }
        }
    } else {
        $dumpbin = Get-ChildItem "${env:ProgramFiles}\Microsoft Visual Studio", "${env:ProgramFiles(x86)}\Microsoft Visual Studio" -Recurse -Filter dumpbin.exe -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "Hostx64\\x64" } | Select-Object -First 1
        if (-not $dumpbin) { throw "objdump/dumpbin não encontrado para conferir as DLLs importadas" }
        foreach ($line in (& $dumpbin.FullName /nologo /imports $exe)) {
            if ($line -match "^\s{4}(\S+\.dll)\s*$") { $cur = $Matches[1].ToLower(); $imports[$cur] = @() }
            elseif ($cur -and $line -match "^\s+[0-9A-Fa-f]+\s+([A-Za-z_]\w*)\s*$") { $imports[$cur] += $Matches[1] }
        }
    }
    if (-not $imports.ContainsKey("hid.dll")) { throw "não consegui ler as DLLs importadas" }
    $net = @($imports.Keys | Where-Object { $_ -match "winhttp|wininet|urlmon|wsock32|webio|dnsapi|iphlpapi|mswsock|winhttpcom" })
    if ($net.Count) { throw "batteryhub-json.exe importa $($net -join ', ')" }
    $wsAllowed = "WSAStartup", "WSACleanup", "WSAGetLastError", "socket", "connect", "send", "recv", "setsockopt", "getsockopt", "closesocket", "shutdown", "ioctlsocket"
    if ($imports.ContainsKey("ws2_32.dll")) {
        $ws = $imports["ws2_32.dll"]
        if (-not $ws.Count) { throw "não consegui ler as funções do ws2_32.dll" }
        $extra = @($ws | Where-Object { $wsAllowed -notcontains $_ })
        if ($extra.Count) { throw "batteryhub-json.exe usa do ws2_32: $($extra -join ', ')" }
        $sockets = @(Get-ChildItem src -Recurse -Filter *.rs | Select-String -Pattern "\bsocket\(" -CaseSensitive |
            Where-Object { $_.Line -notmatch "closesocket" -and $_.Line -notmatch "^\s*//" })
        $notBt = @($sockets | Where-Object { $_.Line -notmatch "AF_BTH" })
        if (-not $sockets.Count -or $notBt.Count) { throw "socket() que não é Bluetooth: $($notBt | ForEach-Object { "$($_.Path):$($_.LineNumber)" })" }
    }

    New-Item -ItemType Directory -Force $out | Out-Null
    # Restos das versões anteriores (C++ até a 1.4, nome antigo até a 1.2.1, HeadsetControl até a 1.4)
    Remove-Item (Join-Path $out "WirelessBattery.exe"), (Join-Path $out "WirelessBattery-source-*.zip"), `
        (Join-Path $out "BatteryHub-source-*.zip"), (Join-Path $out "headsetcontrol*") -ErrorAction SilentlyContinue
    # O Pitwall chama tools\battery\BatteryHub.exe --json (o argumento é ignorado por este exe)
    Copy-Item $exe (Join-Path $out "BatteryHub.exe") -Force
    Copy-Item LICENSE (Join-Path $out "LICENSE-GPL-3.0.txt") -Force
    # GPL: o código-fonte correspondente (com as nossas mudanças) e o diff delas vão junto
    $zip = Join-Path $out "BatteryHub-source-$($Commit.Substring(0,7))-pitwall.zip"
    git archive --format=zip -o $zip HEAD
    if ($LASTEXITCODE) { throw "git archive falhou" }
    git diff --output=PITWALL-CHANGES.diff $Base HEAD
    Compress-Archive -Path PITWALL-CHANGES.diff -DestinationPath $zip -Update
}
finally {
    Pop-Location
}

Get-ChildItem $out | Select-Object Name, Length
