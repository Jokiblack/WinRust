# Instala el fork Jokiblack/WinRust v0.7.1-es.5 como unico shell, con los mismos ajustes que el equipo original.
# PowerShell COMO ADMINISTRADOR. Solo ASCII: asi se lee igual desde un archivo que con irm | iex.
# -Check: hace las comprobaciones y la descarga, y no cambia nada mas.
param([switch]$Check)
& {
    $ErrorActionPreference = 'Stop'
    $url = 'https://github.com/Jokiblack/WinRust/releases/download/v0.7.1-es.5/WinRust.exe'
    $sha = 'D8D76AF8FDB7BA9FA4156E42932ACDA39D38DA614BA01E2EABE3AA78E3B4F712'
    $bak = "$env:ProgramData\WinRust-backup"
    $pf = $env:ProgramFiles
    $winlogon = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $log = $false
    try {
        # --- comprobaciones: nada ha cambiado todavia ---
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not ([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'abre PowerShell como administrador y repite el comando' }
        if (-not [Environment]::Is64BitProcess) { throw 'hace falta PowerShell de 64 bits' }
        # the shell goes to HKCU: it must be the signed-in user's, not another administrator's
        $sid = (Get-Process -Id $PID).SessionId
        $desk = Get-CimInstance Win32_Process -Filter "SessionId=$sid AND (Name='explorer.exe' OR Name='rust-explorer.exe')" | Select-Object -First 1
        if (-not $desk -or (Invoke-CimMethod -InputObject $desk -MethodName GetOwnerSid).Sid -ne $me.User.Value) { throw 'ejecutalo con la misma cuenta que ha iniciado sesion (tiene que ser administradora)' }
        # an exe from another build: "install" would skip what is there and mix both
        $inst = "$pf\WinRust\WinRust.exe"
        $other = (Test-Path $inst) -and (Get-FileHash $inst).Hash -ne $sha
        if ($other) {
            $m = 'ya hay otra version de WinRust. Quitala antes: Configuracion > Aplicaciones instaladas > WinRust > Desinstalar, reinicia y repite'
            if ($Check) { "AVISO: $m" } else { throw $m }
        }

        # --- descarga a una carpeta que solo cambia un administrador, comprobada despues de escrita ---
        $dir = "$pf\WinRust-setup"
        New-Item -ItemType Directory -Force $dir | Out-Null
        $setup = "$dir\WinRust.exe"
        [Net.ServicePointManager]::SecurityProtocol = 'Tls12'
        $ProgressPreference = 'SilentlyContinue'
        'Descargando...'
        Invoke-WebRequest $url -OutFile $setup -UseBasicParsing
        if ((Get-FileHash $setup).Hash -ne $sha) { throw 'la descarga no coincide con la version publicada' }
        'Descarga comprobada.'
        if ($Check) { Remove-Item $dir -Recurse -Force; 'Comprobacion terminada: no se ha instalado nada.'; return }

        # --- copia de seguridad y punto de restauracion (sin el no se instala) ---
        New-Item -ItemType Directory -Force $bak | Out-Null
        Start-Transcript "$bak\instalar.txt" -Force | Out-Null
        $log = $true
        $keys = @{
            winlogon = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
            taskmgr  = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe'
            run      = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run'
        }
        # a repeated run must not replace the copy of the original state
        foreach ($k in $keys.Keys) { if (-not (Test-Path "$bak\$k.reg")) { cmd /c "reg export `"$($keys[$k])`" `"$bak\$k.reg`" >nul 2>&1" } }
        Set-Content "$bak\volver-a-explorer.cmd" -Encoding ascii @'
@echo off
rem Vuelve al Explorer de Windows en el proximo inicio de sesion.
reg delete "HKCU\Software\Microsoft\Windows NT\CurrentVersion\Winlogon" /v Shell /f
powershell -NoProfile -Command "Start-Process schtasks -Verb RunAs -ArgumentList '/change /tn rs-overlay /enable'"
echo Hecho. Cierra sesion y vuelve a entrar.
pause
'@
        'Creando el punto de restauracion...'
        Enable-ComputerRestore -Drive "$env:SystemDrive\"
        Checkpoint-Computer -Description 'Antes de WinRust' -RestorePointType MODIFY_SETTINGS
        $rp = Get-ComputerRestorePoint | Where-Object { [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime) -gt (Get-Date).AddDays(-1) }
        if (-not $rp) { throw 'no hay punto de restauracion: no se ha instalado nada' }

        # --- ajustes de la barra, antes de que arranque ---
        $cfg = "$env:ProgramData\WinRust"
        New-Item -ItemType Directory -Force $cfg | Out-Null
        @{ 'align-left' = '0'; 'bar-size' = '2'; 'icon-size' = '100'; 'style' = 'normal' }.GetEnumerator() | ForEach-Object { Set-Content "$cfg\$($_.Key).txt" $_.Value -NoNewline }

        # --- instalacion (pt = espanol en este fork) ---
        'Instalando... la pantalla puede parpadear.'
        cmd /c "`"$setup`" install rust-search rtaskmgr-win32 topbar rust-explorer wiztree photoview rust-settings --lang pt --yes > `"$bak\out.txt`" 2>&1"
        $code = $LASTEXITCODE
        Get-Content "$bak\out.txt"
        if ($code -ne 0) { throw "el instalador ha fallado (codigo $code): el shell no se ha cambiado. Mira $bak\out.txt" }

        # --- el bloque que el instalador mete en el perfil de PowerShell da error al abrirlo ---
        foreach ($d in 'WindowsPowerShell', 'PowerShell') {
            $p = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "$d\Microsoft.PowerShell_profile.ps1"
            if (-not (Test-Path $p)) { continue }
            $t = [IO.File]::ReadAllText($p)
            $n = [regex]::Replace($t, '(?s)# >>> topbar >>>.*?# <<< topbar <<<\r?\n?', '')
            if ($n -eq $t) { continue }
            if ($n.Trim()) { [IO.File]::WriteAllText($p, $n, (New-Object Text.UTF8Encoding $true)) } else { Remove-Item $p }
        }
        # the bar pins its own file manager: two folder buttons otherwise
        $pin = "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\File Explorer.lnk"
        if (Test-Path $pin) { Move-Item $pin "$bak\File Explorer.lnk" -Force }

        # --- unico shell: solo si la barra y el escritorio ya funcionan ---
        'Esperando a que arranquen la barra y el escritorio...'
        $ok = $false
        for ($i = 0; $i -lt 60 -and -not $ok; $i++) {
            Start-Sleep 2
            $ok = (Get-Process topbar -ErrorAction SilentlyContinue) -and (Get-CimInstance Win32_Process -Filter "Name='rust-explorer.exe'" | Where-Object CommandLine -like '*--desktop*')
        }
        if (-not $ok) { throw 'instalado, pero la barra o el escritorio no arrancan: se deja Explorer como shell. Reinicia y repite el comando' }
        Start-Process "$pf\rust-explorer\rs-shell.exe" '--enable' -Wait -WindowStyle Hidden
        if ((Get-ItemProperty $winlogon -Name Shell -ErrorAction SilentlyContinue).Shell -notlike '*rs-shell.exe') { throw 'instalado, pero no se ha podido poner como shell: sigue Explorer' }
        # rs-shell starts everything now; the overlay would run twice
        Disable-ScheduledTask rs-overlay | Out-Null
        Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
        ''
        'LISTO. Reinicia el equipo.'
        "Para volver atras: $bak\volver-a-explorer.cmd, o desinstala WinRust en Configuracion > Aplicaciones instaladas."
    }
    catch { Write-Host "PARADO: $($_.Exception.Message)" -ForegroundColor Red }
    finally { if ($log) { Stop-Transcript | Out-Null } }
}
