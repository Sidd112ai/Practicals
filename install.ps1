# =====================================================================
# Practicals - one-command installer for Windows (PowerShell)
#
#   irm <URL-of-this-file> | iex
#
# Nothing to install first: PowerShell is already on every Windows PC.
# Asks for your login, shows Java OOP / Data Structures, and when you
# type a practical number it saves two files and opens them:
#   * <Subject>_Practical_N.txt   (aim, theory and program)
#   * the program-only .java / .c file
# Uses the JDK already on the computer. A C compiler is only downloaded
# (portable, no admin rights) if you choose to run a C program and the
# computer has none; Python is handled the same way for the Python practicals.
# =====================================================================
$ApiUrl = 'PASTE_YOUR_SUPABASE_URL_HERE'
$ApiKey = 'PASTE_YOUR_ANON_KEY_HERE'

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'
    try {
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }

    $IsWin = ($env:OS -eq 'Windows_NT')

    if ($ApiUrl -like 'PASTE_*' -or $ApiKey -like 'PASTE_*') {
        Write-Host 'This installer is not configured yet (ApiUrl / ApiKey are empty).' -ForegroundColor Red
        return
    }

    # ------------------------------------------------------------ helpers
    function Read-Secret([string]$Prompt) {
        if ([Console]::IsInputRedirected) { return (Read-Host -Prompt $Prompt) }
        try {
            $s = Read-Host -Prompt $Prompt -AsSecureString
            $cred = New-Object System.Net.NetworkCredential('', $s)
            return $cred.Password
        } catch {
            return (Read-Host -Prompt $Prompt)
        }
    }

    function Invoke-Rpc([string]$Name, $Body) {
        $json    = $Body | ConvertTo-Json -Compress
        $headers = @{ apikey = $ApiKey }
        if ($ApiKey -like 'eyJ*') { $headers['Authorization'] = 'Bearer ' + $ApiKey }
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        $r = Invoke-WebRequest -Uri ($ApiUrl.TrimEnd('/') + '/rest/v1/rpc/' + $Name) -Method Post `
                -Headers $headers -ContentType 'application/json' -Body $bytes -UseBasicParsing
        try {
            $stream = $r.RawContentStream
            $stream.Position = 0
            return [Text.Encoding]::UTF8.GetString($stream.ToArray())
        } catch {
            return [string]$r.Content
        }
    }

    # Windows PowerShell 5.1 and PowerShell 7 return JSON arrays differently; always give back a real array
    function ConvertFrom-JsonArray([string]$Text) {
        $parsed = ConvertFrom-Json $Text
        if ($null -eq $parsed) { return ,@() }
        return ,@($parsed)
    }

    function Get-BaseDir {
        if ($env:PRACTICALS_DIR) { return $env:PRACTICALS_DIR }
        $desktop = [Environment]::GetFolderPath('Desktop')
        if (-not $desktop -or -not (Test-Path $desktop)) { $desktop = $HOME }
        return (Join-Path $desktop 'practicals')
    }

    function Find-Java([string]$Exe) {
        $c = Get-Command $Exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source }
        $roots = @()
        if ($env:JAVA_HOME) { $roots += $env:JAVA_HOME }
        foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
            if (-not $pf) { continue }
            foreach ($v in 'Java', 'Eclipse Adoptium', 'Microsoft', 'Zulu', 'Amazon Corretto', 'BellSoft', 'Semeru', 'AdoptOpenJDK') {
                $d = Join-Path $pf $v
                if (Test-Path $d) {
                    foreach ($sub in (Get-ChildItem $d -Directory -ErrorAction SilentlyContinue)) { $roots += $sub.FullName }
                }
            }
        }
        foreach ($r in $roots) {
            $p = Join-Path $r ('bin\' + $Exe + '.exe')
            if (Test-Path $p) { return $p }
        }
        return $null
    }

    function Find-CCompiler {
        foreach ($n in 'gcc', 'tcc', 'clang', 'cc') {
            $c = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($c) { return $c.Source }
        }
        $tools = Join-Path (Get-BaseDir) 'tools'
        $cands = @(
            (Join-Path $tools 'mingw64\bin\gcc.exe'),
            'C:\MinGW\bin\gcc.exe',
            'C:\msys64\ucrt64\bin\gcc.exe',
            'C:\msys64\mingw64\bin\gcc.exe',
            'C:\TDM-GCC-64\bin\gcc.exe'
        )
        foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
            if (-not $pf) { continue }
            $cands += (Join-Path $pf 'CodeBlocks\MinGW\bin\gcc.exe')
            $cands += (Join-Path $pf 'Dev-Cpp\MinGW64\bin\gcc.exe')
        }
        foreach ($p in $cands) { if ($p -and (Test-Path $p)) { return $p } }
        return $null
    }

    function Install-PortableGcc {
        $tools = Join-Path (Get-BaseDir) 'tools'
        New-Item -ItemType Directory -Force -Path $tools | Out-Null
        Write-Host 'Looking up the latest portable GCC...'
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/brechtsanders/winlibs_mingw/releases/latest' `
                 -Headers @{ 'User-Agent' = 'practicals-installer' }
        $asset = $rel.assets | Where-Object {
            $_.name -match '^winlibs-x86_64-posix-seh-gcc-[0-9.]+-mingw-w64ucrt-[0-9.]+-r[0-9]+\.zip$'
        } | Select-Object -First 1
        if (-not $asset) { throw 'Could not find a GCC download.' }
        $zip = Join-Path $tools 'gcc.zip'
        Write-Host ('Downloading ' + $asset.name + ' (' + [math]::Round($asset.size / 1MB) + ' MB). Please wait, this can take a few minutes...')
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing
        Write-Host 'Unpacking...'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $old = Join-Path $tools 'mingw64'
        if (Test-Path $old) { Remove-Item $old -Recurse -Force }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $tools)
        Remove-Item $zip -Force
        return (Find-CCompiler)
    }

    function Find-Python {
        foreach ($n in 'python', 'python3') {
            $c = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($c -and $c.Source -notlike '*\WindowsApps\*') { return @{ Exe = $c.Source; Args = @() } }
        }
        $py = Get-Command py -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($py) { return @{ Exe = $py.Source; Args = @('-3') } }
        $cands = @(Join-Path (Join-Path (Get-BaseDir) 'tools') 'python\python.exe')
        if ($env:LOCALAPPDATA) {
            $installs = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Programs\Python') -Directory -ErrorAction SilentlyContinue
            foreach ($d in $installs) { $cands += (Join-Path $d.FullName 'python.exe') }
        }
        foreach ($p in $cands) { if (Test-Path $p) { return @{ Exe = $p; Args = @() } } }
        return $null
    }

    function Install-PortablePython {
        $tools = Join-Path (Get-BaseDir) 'tools'
        New-Item -ItemType Directory -Force -Path $tools | Out-Null
        $arch = 'win32'
        if ([Environment]::Is64BitOperatingSystem) { $arch = 'amd64' }
        $url = 'https://www.python.org/ftp/python/3.12.8/python-3.12.8-embed-' + $arch + '.zip'
        $zip = Join-Path $tools 'python.zip'
        Write-Host 'Downloading portable Python (about 10 MB)...'
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $dest = Join-Path $tools 'python'
        if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
        Remove-Item $zip -Force
        $exe = Join-Path $dest 'python.exe'
        if (Test-Path $exe) { return @{ Exe = $exe; Args = @() } }
        return $null
    }

    function Open-Files([string[]]$Files, [string]$Dir) {
        if (-not $IsWin) { return }
        try {
            $code = Get-Command code -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($code) {
                & $code.Source $Dir @Files 2>$null | Out-Null
            } else {
                foreach ($f in $Files) { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $f + '"') }
                Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $Dir + '"')
            }
        } catch { }
    }

    function Invoke-Program([string]$Dir, [string]$File) {
        $ErrorActionPreference = 'Continue'
        $stem = [IO.Path]::GetFileNameWithoutExtension($File)
        $fileExt = [IO.Path]::GetExtension($File).ToLower()

        if ($fileExt -eq '.java') {
            $javac = Find-Java 'javac'
            if (-not $javac) {
                Write-Host 'The JDK (javac) was not found on this computer, so it cannot be compiled here. The files are saved.' -ForegroundColor Yellow
                return
            }
            $bin  = Split-Path $javac
            $java = $null
            foreach ($n in 'java.exe', 'java') { if (-not $java -and (Test-Path (Join-Path $bin $n))) { $java = Join-Path $bin $n } }
            if (-not $java) { $java = Find-Java 'java' }
            # a file that starts with "package xyz;" must be compiled with -d . and run as xyz.ClassName
            $cls = $stem
            $m = Select-String -Path (Join-Path $Dir $File) -Pattern '^\s*package\s+([A-Za-z0-9_.]+)\s*;' | Select-Object -First 1
            if ($m) { $cls = $m.Matches[0].Groups[1].Value + '.' + $stem }
            Push-Location $Dir
            try {
                & $javac -d . $File
                if ($LASTEXITCODE -eq 0) { & $java $cls }
            } finally { Pop-Location }
        }
        elseif ($fileExt -eq '.c') {
            $gcc = Find-CCompiler
            if (-not $gcc) {
                $a = Read-Host 'No C compiler was found. Download a portable one now (several hundred MB, one time, no admin needed)? [Y/n]'
                if ($a -match '^[nN]') {
                    Write-Host 'OK. Open the saved .c file in the C compiler that is installed on this computer.'
                    return
                }
                try { $gcc = Install-PortableGcc } catch {
                    Write-Host ('Could not download a compiler: ' + $_.Exception.Message) -ForegroundColor Yellow
                    Write-Host 'Open the saved .c file in the C compiler that is installed on this computer.'
                    return
                }
                if (-not $gcc) { Write-Host 'Compiler setup failed.' -ForegroundColor Yellow; return }
            }
            $exeExt = ''
            if ($IsWin) { $exeExt = '.exe' }
            $exe = Join-Path $Dir ($stem + $exeExt)
            $oldPath = $env:PATH
            $sep = [IO.Path]::PathSeparator
            $env:PATH = (Split-Path $gcc) + $sep + $env:PATH
            Push-Location $Dir
            try {
                & $gcc $File -o $exe
                if ($LASTEXITCODE -eq 0) { & $exe }
            } finally { Pop-Location; $env:PATH = $oldPath }
        }
        elseif ($fileExt -eq '.py') {
            $py = Find-Python
            if (-not $py) {
                $a = Read-Host 'Python was not found. Download a small portable Python now (about 10 MB, no admin needed)? [Y/n]'
                if ($a -match '^[nN]') {
                    Write-Host 'OK. Open the saved .py file with Python on this computer.'
                    return
                }
                try { $py = Install-PortablePython } catch {
                    Write-Host ('Could not download Python: ' + $_.Exception.Message) -ForegroundColor Yellow
                    Write-Host 'Open the saved .py file with Python on this computer.'
                    return
                }
                if (-not $py) { Write-Host 'Python setup failed.' -ForegroundColor Yellow; return }
            }
            Push-Location $Dir
            try { & $py.Exe @($py.Args) $File } finally { Pop-Location }
        }
        else {
            Write-Host 'Do not know how to run this type of file.' -ForegroundColor Yellow
        }
    }

    function Save-Practical([string]$Key, [int]$Num, [string]$Label, [hashtable]$Creds) {
        $body = @{ p_user = $Creds.u; p_pass = $Creds.p; p_subject = $Key; p_num = $Num }
        $data = ConvertFrom-JsonArray (Invoke-Rpc 'get_practical' $body)
        if ($data.Count -lt 1) {
            Write-Host 'Could not get that practical (access denied or it does not exist).' -ForegroundColor Yellow
            return
        }
        $p = $data[0]
        $fname = [IO.Path]::GetFileName([string]$p.filename)
        if ($fname -notmatch '^[A-Za-z0-9_.-]+$') { throw 'Unsafe file name received from the server.' }

        $dir = Join-Path (Get-BaseDir) ("${Label}_Practical_${Num}")
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $txtName = "${Label}_Practical_${Num}.txt"
        $line = '=============================================='
        $txt = "${Label} PRACTICAL ${Num}: $($p.title)`n$line`n`nAIM`n---`n$($p.aim)`n`nTHEORY`n------`n$($p.theory)`n`nPROGRAM`n-------`n$($p.program)`n"
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::WriteAllText((Join-Path $dir $txtName), ($txt -replace "`r?`n", "`r`n"), $utf8)
        [IO.File]::WriteAllText((Join-Path $dir $fname), (([string]$p.program + "`n") -replace "`r?`n", "`r`n"), $utf8)

        Write-Host ''
        Write-Host "Saved in $dir" -ForegroundColor Green
        Write-Host "  $txtName   (aim, theory and program)"
        Write-Host "  $fname   (program only)"
        Open-Files @((Join-Path $dir $txtName), (Join-Path $dir $fname)) $dir

        $run = Read-Host 'Run the program now? [y/N]'
        if ($run -match '^[yY]') { Invoke-Program $dir $fname }
    }

    function Show-Section([string]$Key, [string]$Title, [string]$Label, $List, [hashtable]$Creds) {
        $items = @($List | Where-Object { $_.subject -eq $Key } | Sort-Object { [int]$_.num })
        if ($items.Count -eq 0) { Write-Host 'No practicals available here yet.'; return }
        Write-Host ''
        Write-Host "--- $Title ---"
        foreach ($i in $items) { Write-Host (' {0}. {1}' -f $i.num, $i.title) }
        Write-Host ' b. Back'
        $choice = (Read-Host 'Practical number').Trim()
        if ($choice -eq 'b') { return }
        $n = 0
        if (-not [int]::TryParse($choice, [ref]$n) -or -not ($items | Where-Object { [int]$_.num -eq $n })) {
            Write-Host 'No such practical.'; return
        }
        Save-Practical $Key $n $Label $Creds
    }

    # ------------------------------------------------------------ main
    try {
        Write-Host ''
        Write-Host '=== Practicals ===' -ForegroundColor Cyan

        $creds = $null
        for ($attempt = 0; $attempt -lt 3 -and -not $creds; $attempt++) {
            $u = (Read-Host 'Username').Trim()
            $p = Read-Secret 'Password'
            $res = (Invoke-Rpc 'app_login' @{ p_user = $u; p_pass = $p }).Trim()
            if ($res -eq 'true') { $creds = @{ u = $u; p = $p }; Write-Host 'Login successful.' -ForegroundColor Green }
            else { Write-Host 'Invalid username or password.' -ForegroundColor Yellow }
        }
        if (-not $creds) { return }

        $list = ConvertFrom-JsonArray (Invoke-Rpc 'list_practicals' @{ p_user = $creds.u; p_pass = $creds.p })

        while ($true) {
            Write-Host ''
            Write-Host '=== Practicals ==='
            Write-Host ' 1. Java OOP'
            Write-Host ' 2. Data Structures (C and Python)'
            Write-Host ' q. Quit'
            $c = (Read-Host '>').Trim()
            if ($c -eq 'q') { break }
            elseif ($c -eq '1') { Show-Section 'java' 'Java OOP' 'Java_OOP' $list $creds }
            elseif ($c -eq '2') { Show-Section 'c' 'Data Structures (C and Python)' 'DS' $list $creds }
            else { Write-Host 'Invalid choice.' }
        }
    } catch {
        Write-Host ''
        Write-Host ('Something went wrong: ' + $_.Exception.Message) -ForegroundColor Red
        Write-Host 'Check your internet connection and try the command again.'
    }
}
