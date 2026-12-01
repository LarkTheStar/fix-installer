# Pester 5 tests for the Black Ops 4 / Battle.net part of install.ps1.
# Run them with tests\Invoke-Tests.ps1 (they run next to install.Tests.ps1).
#
# Battle.net's Agent is replaced by a small HTTP server on 127.0.0.1 that answers the
# documented endpoints and records every request, so the exact bodies the utility sends
# are checked. Nothing on the machine is touched: no Battle.net, no registry writes, no
# downloads.

BeforeAll {
    . "$PSScriptRoot\Import-InstallScript.ps1"

    # Battle.net's Agent is a local HTTP service. This stand-in speaks the same shape:
    # GET /agent (auth), POST /install, POST /install/<uid>, POST /update/<uid> and the
    # progress GET, and keeps the method, path, Authorization header and body of every
    # request it received.
    function Start-TestAgentServer {
        param(
            [string]$Token = 'test-token',
            [switch]$DenySession,
            [string]$QueueError = '',
            [double[]]$Progress = @(1.0),
            [switch]$HandOver,
            [string]$GameInstallDir = '',
            [switch]$GameInstalled
        )
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $state = [hashtable]::Synchronized(@{
            Requests = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
            Step = 0
        })
        $shell = [powershell]::Create()
        $serverScript = @'
param($listener, $token, $denySession, $queueError, $progress, $handOver, $state, $gameInstallDir, $gameInstalled)

function Send-AgentJson($stream, $status, $json) {
    $body = [Text.Encoding]::UTF8.GetBytes($json)
    $head = 'HTTP/1.1 ' + $status + "`r`nContent-Type: application/json`r`nContent-Length: " + $body.Length + "`r`nConnection: close`r`n`r`n"
    $headBytes = [Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($headBytes, 0, $headBytes.Length)
    $stream.Write($body, 0, $body.Length)
    $stream.Flush()
}

while ($true) {
    try { $client = $listener.AcceptTcpClient() } catch { break }
    try {
        $stream = $client.GetStream()
        $bytes = New-Object System.Collections.Generic.List[byte]
        while ($true) {
            $value = $stream.ReadByte()
            if ($value -lt 0) { break }
            $bytes.Add([byte]$value)
            $count = $bytes.Count
            if ($count -ge 4 -and $bytes[$count - 4] -eq 13 -and $bytes[$count - 3] -eq 10 -and $bytes[$count - 2] -eq 13 -and $bytes[$count - 1] -eq 10) { break }
        }
        $head = [Text.Encoding]::ASCII.GetString($bytes.ToArray())
        $length = 0
        $authorization = ''
        foreach ($line in ($head -split "`r`n")) {
            if ($line -match '^Content-Length:\s*(\d+)') { $length = [int]$Matches[1] }
            if ($line -match '^Authorization:\s*(.+)$') { $authorization = $Matches[1].Trim() }
        }
        if ($head -match 'Expect: 100-continue') {
            $cont = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 100 Continue`r`n`r`n")
            $stream.Write($cont, 0, $cont.Length)
            $stream.Flush()
        }
        $body = ''
        if ($length -gt 0) {
            $buffer = New-Object byte[] $length
            $read = 0
            while ($read -lt $length) {
                $chunk = $stream.Read($buffer, $read, $length - $read)
                if ($chunk -le 0) { break }
                $read += $chunk
            }
            $body = [Text.Encoding]::UTF8.GetString($buffer, 0, $read)
        }
        $requestLine = ($head -split "`r`n")[0]
        $parts = $requestLine -split ' '
        $method = $parts[0]
        $path = ($parts[1] -split '\?')[0]
        [void]$state.Requests.Add([pscustomobject]@{ Method = $method; Path = $path; Body = $body; Authorization = $authorization })
        if ($path -eq '/agent' -and $method -eq 'GET') {
            if ($denySession) { Send-AgentJson $stream '403 Forbidden' '{"error":2}'; continue }
            Send-AgentJson $stream '200 OK' ('{"authorization":"' + $token + '","region":"us"}')
            continue
        }
        if ($authorization -ne $token) { Send-AgentJson $stream '403 Forbidden' '{"error":3}'; continue }
        if ($path -eq '/install' -and $method -eq 'POST') {
            if ($queueError) { Send-AgentJson $stream '200 OK' ('{"error":' + $queueError + ',"form":{"game_dir":{"error":' + $queueError + '}}}'); continue }
            Send-AgentJson $stream '200 OK' '{"result":"ok"}'
            continue
        }
        if ($path -eq '/install/viper' -and $method -eq 'POST') { Send-AgentJson $stream '200 OK' '{"result":"ok"}'; continue }
        if ($path -eq '/update/viper' -and $method -eq 'POST') { Send-AgentJson $stream '200 OK' '{"result":"ok"}'; continue }
        # Where Battle.net's own record has the game, and whether that install is finished.
        if ($path -eq '/game/viper' -and $method -eq 'GET') {
            $payload = [ordered]@{ product = 'viper'; install_dir = [string]$gameInstallDir; installed = [bool]$gameInstalled
                download_complete = $false; playable = $false; update_progress = 0.0; local_version = '' } | ConvertTo-Json -Compress
            Send-AgentJson $stream '200 OK' $payload
            continue
        }
        if ($path -eq '/install/viper' -and $method -eq 'GET') {
            if ($handOver) { Send-AgentJson $stream '403 Forbidden' '{"error":4}'; continue }
            $index = [Math]::Min($state.Step, $progress.Count - 1)
            $value = [double]$progress[$index]
            $state.Step = $state.Step + 1
            $complete = 'false'
            if ($value -ge 1.0) { $complete = 'true' }
            Send-AgentJson $stream '200 OK' ('{"progress":' + $value.ToString([cultureinfo]::InvariantCulture) + ',"playable":true,"download_complete":' + $complete + '}')
            continue
        }
        Send-AgentJson $stream '404 Not Found' '{}'
    } catch { } finally { $client.Close() }
}
'@
        [void]$shell.AddScript($serverScript).AddArgument($listener).AddArgument($Token).AddArgument([bool]$DenySession).AddArgument($QueueError).AddArgument([double[]]$Progress).AddArgument([bool]$HandOver).AddArgument($state).AddArgument([string]$GameInstallDir).AddArgument([bool]$GameInstalled)
        $handle = $shell.BeginInvoke()
        [pscustomobject]@{ Base = ('http://127.0.0.1:' + $listener.LocalEndpoint.Port); Listener = $listener; Shell = $shell; Handle = $handle; State = $state }
    }

    function Stop-TestAgentServer {
        param($Server)
        $Server.Listener.Stop()
        try { [void]$Server.Shell.EndInvoke($Server.Handle) } catch { }
        $Server.Shell.Dispose()
    }

    function Get-AgentRequests {
        param($Server, [string]$Method = '', [string]$Path = '')
        $items = @($Server.State.Requests)
        if ($Method) { $items = @($items | Where-Object { $_.Method -eq $Method }) }
        if ($Path) { $items = @($items | Where-Object { $_.Path -eq $Path }) }
        return $items
    }

    # The Agent object Get-BattleNetAgent returns, pointed at the test server.
    function New-TestAgent {
        param($Server)
        return [pscustomobject]@{ Base = $Server.Base; Port = 0; Token = 'test-token'; ProcessId = 0; Owned = $false; AgentPath = ''; LogDirectory = '' }
    }

    # Runs the download watch the way its timer does (a tick every couple of seconds), in
    # short steps, until it ends or the ticks run out.
    function Wait-TestGameWatch {
        param($Watch, [int]$Ticks = 100)
        for ($tick = 0; $tick -lt $Ticks -and [string]$Watch.State -eq 'Watching'; $tick++) {
            Update-BattleNetGameWatch
            if ([string]$Watch.State -ne 'Watching') { break }
            Start-Sleep -Milliseconds 50
        }
        return $Watch
    }
}

AfterAll {
    $global:SandboxRoot = ''
}

Describe 'Battle.net Agent details' {
    It 'reads the session token from Agent.dat' {
        $directory = Join-Path $TestDrive 'agent-dat'
        $null = New-Item -ItemType Directory -Path $directory -Force
        $bytes = [Text.Encoding]::ASCII.GetBytes("cfg`0authorization: abc123XYZ789`0end")
        [IO.File]::WriteAllBytes((Join-Path $directory 'Agent.dat'), $bytes)
        Get-BattleNetAgentTokenFromFiles -AgentDirectory $directory | Should -Be 'abc123XYZ789'
    }

    It 'falls back to the newest Agent log when Agent.dat has no token' {
        $directory = Join-Path $TestDrive 'agent-log'
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Logs') -Force
        Set-Content -LiteralPath (Join-Path $directory 'Logs/Agent-2.log') -Value '[I] authorization: token-from-log-42'
        Get-BattleNetAgentTokenFromFiles -AgentDirectory $directory | Should -Be 'token-from-log-42'
    }

    It 'reads the loopback port the Agent logged' {
        $directory = Join-Path $TestDrive 'agent-port'
        $null = New-Item -ItemType Directory -Path $directory -Force
        Set-Content -LiteralPath (Join-Path $directory 'Agent-1.log') -Value '[I] listening on 127.0.0.1:51234'
        Get-BattleNetAgentPortFromLog -LogDirectory $directory | Should -Be 51234
    }

    It 'finds a port a process is listening on' {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try {
            Get-BattleNetListeningPort -ProcessId $PID -TimeoutSeconds 5 | Should -BeGreaterThan 0
        } finally { $listener.Stop() }
    }

    It 'does not start a process just to look at the session' {
        Mock Get-Process { @() }
        Mock Start-Process { throw 'nothing may be started by a status check' }
        Get-BattleNetAgent -NoStart | Should -BeNullOrEmpty
    }

    It 'sends viper with enUS in every language field' {
        $folder = Join-Path $TestDrive 'BO4'
        $body = New-BattleNetInstallBody -Uid 'viper' -GameFolder $folder -Locale 'enUS' -Region 'eu'
        $body.Queue.uid | Should -Be 'viper'
        $body.Queue.instructions_patch_url | Should -Be 'http://eu.patch.battle.net:1119/viper'
        $body.Queue.instructions_product | Should -Be 'NGDP'
        $body.Queue.priority.insert_at_head | Should -BeTrue
        $body.Finalize.finalized | Should -BeTrue
        $body.Finalize.game_dir | Should -Be $folder
        ($body.Finalize.language -join ',') | Should -Be 'enUS'
        $body.Finalize.selected_locale | Should -Be 'enUS'
        $body.Finalize.selected_asset_locale | Should -Be 'enUS'
        $body.Start.uid | Should -Be 'viper'
    }

    It 'always writes enUS to the product launch options' {
        Mock Test-Path { $false }
        Mock New-Item { }
        Mock Set-ItemProperty { }
        Set-BattleNetProductLocale -Product 'VIPR' -Locale 'enUS' | Should -BeTrue
        Should -Invoke Set-ItemProperty -Times 2 -Exactly
        Should -Invoke Set-ItemProperty -ParameterFilter { $Name -eq 'LOCALE' -and $Value -eq 'enUS' }
        Should -Invoke Set-ItemProperty -ParameterFilter { $Name -eq 'LOCALE_AUDIO' -and $Value -eq 'enUS' }
    }
}

Describe 'Queuing Black Ops 4 in Battle.net' {
    # The download is followed by a DispatcherTimer; the type lives in WindowsBase.
    BeforeAll { Add-Type -AssemblyName WindowsBase }

    AfterEach {
        Stop-BattleNetGameWatch
        Stop-Bo4DownloadAdopt
        $global:Bo4SetupPanel = $null
    }

    It 'sends the install, the folder and the language, then follows the download' {
        $folder = Join-Path $TestDrive 'bo4-happy'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(0.35, 1.0)
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            # The download is watched by a timer, one look at the Agent per tick.
            $result.State | Should -Be 'Watching'
            $null = Wait-TestGameWatch -Watch $result
            $result.State | Should -Be 'Complete'
            $result.Complete | Should -BeTrue
            $result.Ok | Should -BeTrue
            # The progress the Agent reported is the progress the watch holds.
            $result.Percent | Should -Be 100
            $result.Locale | Should -Be 'enUS'
            $result.Folder | Should -Be $folder

            $queue = @(Get-AgentRequests $agent 'POST' '/install')
            $queue.Count | Should -Be 1
            $queue[0].Authorization | Should -Be 'test-token'
            $queued = $queue[0].Body | ConvertFrom-Json
            $queued.uid | Should -Be 'viper'
            $queued.instructions_patch_url | Should -Be 'http://us.patch.battle.net:1119/viper'
            $queued.instructions_product | Should -Be 'NGDP'
            [int64]$queued.monitor_pid | Should -Be $PID
            $queued.priority.insert_at_head | Should -BeTrue

            $finalize = @(Get-AgentRequests $agent 'POST' '/install/viper')
            $finalize.Count | Should -Be 1
            $final = $finalize[0].Body | ConvertFrom-Json
            $final.finalized | Should -BeTrue
            $final.game_dir | Should -Be $folder
            ($final.language -join ',') | Should -Be 'enUS'
            $final.selected_locale | Should -Be 'enUS'
            $final.selected_asset_locale | Should -Be 'enUS'

            @(Get-AgentRequests $agent 'POST' '/update/viper').Count | Should -Be 1
            # enUS went into Battle.net's launch options too.
            Should -Invoke Set-BattleNetProductLocale -ParameterFilter { $Product -eq 'VIPR' -and $Locale -eq 'enUS' }
        } finally { Stop-TestAgentServer $agent }
    }

    It 'treats Battle.net taking the install over as success' {
        $folder = Join-Path $TestDrive 'bo4-handover'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -HandOver
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            $result.State | Should -Be 'Watching'
            $null = Wait-TestGameWatch -Watch $result
            $result.State | Should -Be 'HandedOver'
            $result.HandedOver | Should -BeTrue
            $result.Ok | Should -BeTrue
            $result.Complete | Should -BeFalse
        } finally { Stop-TestAgentServer $agent }
    }

    It 'reports an Agent error code instead of claiming success' {
        $folder = Join-Path $TestDrive 'bo4-error'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -QueueError 7
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*refused*'
            @(Get-AgentRequests $agent 'POST' '/install/viper').Count | Should -Be 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'refuses to queue over a half-finished install Battle.net still points at' {
        $folder = Join-Path $TestDrive 'bo4-partial-chosen'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $previous = Join-Path $TestDrive 'bo4-partial-old'
        $null = New-Item -ItemType Directory -Path (Join-Path $previous 'Data') -Force
        Set-Content -LiteralPath (Join-Path $previous '.patch.result') -Value '5011'
        $agent = Start-TestAgentServer -GameInstallDir $previous
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            Mock Start-BattleNetGameWatch { throw 'a refused install must not be watched' }
            $message = ''
            $blocked = $null
            try { $null = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } catch { $message = $_.Exception.Message; $blocked = $_.Exception }
            $message | Should -Match 'half-finished'
            $message | Should -Match 'Uninstall'
            $message | Should -Match ([regex]::Escape($previous))
            $message | Should -Match 'Nothing was changed'
            # Marked as a refusal to act on, so the window shows it as one message box
            # instead of an ACTION FAILED stack trace.
            [bool]$blocked.Data['CodhqBlocked'] | Should -BeTrue
            @(Get-AgentRequests $agent 'POST' '/install').Count | Should -Be 0
            @(Get-AgentRequests $agent 'POST' '/update/viper').Count | Should -Be 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'points at the folder Battle.net already has the game in' {
        $folder = Join-Path $TestDrive 'bo4-elsewhere-chosen'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $previous = Join-Path $TestDrive 'bo4-elsewhere'
        $null = New-Item -ItemType Directory -Path $previous -Force
        [IO.File]::WriteAllText((Join-Path $previous 'BlackOps4.exe'), 'placeholder')
        $agent = Start-TestAgentServer -GameInstallDir $previous -GameInstalled
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $message = ''
            $blocked = $null
            try { $null = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } catch { $message = $_.Exception.Message; $blocked = $_.Exception }
            $message | Should -Match 'already has'
            $message | Should -Match 'Change folder'
            $message | Should -Match ([regex]::Escape($previous))
            [bool]$blocked.Data['CodhqBlocked'] | Should -BeTrue
            @(Get-AgentRequests $agent 'POST' '/install').Count | Should -Be 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'queues when the folder Battle.net remembers is gone' {
        $folder = Join-Path $TestDrive 'bo4-record-gone-chosen'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -GameInstallDir (Join-Path $TestDrive 'bo4-record-gone') -Progress @(1.0)
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            $result.State | Should -Be 'Watching'
            $null = Wait-TestGameWatch -Watch $result
            $result.State | Should -Be 'Complete'
            @(Get-AgentRequests $agent 'POST' '/install').Count | Should -Be 1
        } finally { Stop-TestAgentServer $agent }
    }

    It 'refuses a folder that already holds something' {
        $folder = Join-Path $TestDrive 'bo4-occupied'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Set-Content -LiteralPath (Join-Path $folder 'notes.txt') -Value 'mine'
        Mock Get-BattleNetAgent { throw 'the Agent must not be asked about an occupied folder' }
        { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*empty folder*'
    }

    It 'points at Battle.net''s own installer when Battle.net is not installed' {
        $folder = Join-Path $TestDrive 'bo4-nobnet'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Mock Test-BattleNetInstalled { $false }
        Mock Get-BattleNetAgent { throw 'the Agent must not be looked for when Battle.net is missing' }
        { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*downloader.battle.net*'
    }

    It 'reads the session token from the Agent over loopback' {
        $agent = Start-TestAgentServer
        try {
            $call = Invoke-BattleNetAgentCall -Base $agent.Base -Path '/agent' -TimeoutSeconds 10
            $call.Ok | Should -BeTrue
            $call.Data.authorization | Should -Be 'test-token'
        } finally { Stop-TestAgentServer $agent }
    }

    It 'reports a refused session as a failure, not as data' {
        $agent = Start-TestAgentServer
        try {
            $call = Invoke-BattleNetAgentCall -Base $agent.Base -Path '/agent' -Token 'wrong' -TimeoutSeconds 10
            $call.Ok | Should -BeTrue
            $refused = Invoke-BattleNetAgentCall -Base $agent.Base -Path '/install' -Token 'wrong' -Method 'Post' -Body @{ uid = 'viper' } -TimeoutSeconds 10
            $refused.Ok | Should -BeFalse
            $refused.Status | Should -Be 403
        } finally { Stop-TestAgentServer $agent }
    }
}

Describe 'Finding Battle.net' {
    It 'finds an install outside Program Files' {
        # A custom folder such as D:\Battle.net is recorded in the uninstall entry, not in
        # Program Files, so that is where the check has to look too.
        $folder = Join-Path $TestDrive 'BattleNetOnAnotherDrive'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'Battle.net.exe'), 'placeholder')
        Mock Get-ItemProperty { [pscustomobject]@{ InstallLocation = $folder; DisplayIcon = '' } } `
            -ParameterFilter { $LiteralPath -eq 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Battle.net' }
        (Get-BattleNetRegisteredExecutable) | Should -BeExactly (Join-Path $folder 'Battle.net.exe')
    }

    It 'reads the uninstall entry''s icon path when InstallLocation is empty' {
        $folder = Join-Path $TestDrive 'BattleNetIconOnly'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $exe = Join-Path $folder 'Battle.net.exe'
        [IO.File]::WriteAllText($exe, 'placeholder')
        Mock Get-ItemProperty { [pscustomobject]@{ InstallLocation = ''; DisplayIcon = ('"' + $exe + '",0') } } `
            -ParameterFilter { $LiteralPath -like '*Uninstall\Battle.net' }
        (Get-BattleNetRegisteredExecutable) | Should -BeExactly $exe
    }

    It 'does not count the key Battle.net leaves behind as an install' {
        # No real uninstall entry either: the machine running the tests may have Battle.net.
        Mock Get-ItemProperty { throw 'no uninstall entry' } `
            -ParameterFilter { $LiteralPath -like '*CurrentVersion\Uninstall\Battle.net' }
        Mock Get-ItemProperty { [pscustomobject]@{ InstallPath = (Join-Path $TestDrive 'removed') } } `
            -ParameterFilter { $LiteralPath -like '*Blizzard Entertainment\Battle.net' }
        (Get-BattleNetRegisteredExecutable) | Should -BeExactly ''
        Mock Get-BattleNetExecutable { '' }
        Test-BattleNetInstalled | Should -BeFalse
    }
}

Describe 'The Black Ops 4 card' {
    It 'is a folder-pick game whose client waits for the game itself' {
        $game = Get-CatalogGame -Id 'bo4'
        $game.AllowEmptyFolder | Should -BeTrue
        $game.NeedsGameFirst | Should -BeTrue
        $game.BattleNet.Uid | Should -Be 'viper'
        $game.BattleNet.Product | Should -Be 'viper'
        $game.BattleNet.Locale | Should -Be 'enUS'
        $game.BattleNet.RegistryProduct | Should -Be 'VIPR'
        $game.BattleNet.SetupLabel | Should -Be 'Set up Black Ops 4'
        # Battle.net's own installer, not its download page: the address answers with
        # Battle.net-Setup.exe itself.
        $game.BattleNet.GetUrl | Should -BeExactly 'https://downloader.battle.net/download/getInstallerForGame?os=win&gameProgram=BATTLENET_APP&version=Live'

        $folder = Join-Path $TestDrive 'bo4-card'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $install = @(Get-GameClientButtons -Game $game -GameFolder $folder | Where-Object { $_.Action -eq 'install' })[0]
        $install.Enabled | Should -BeFalse
        $install.Tip | Should -Match 'Battle.net'
        { Install-GameClient -GameId 'bo4' -ClientId 'shield' -GameFolder $folder } | Should -Throw '*Battle.net*'

        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        @(Get-GameClientButtons -Game $game -GameFolder $folder | Where-Object { $_.Action -eq 'install' })[0].Enabled | Should -BeTrue
    }
}

Describe 'The Set up Black Ops 4 panel' {
    It 'shows the guide in order with what is still missing' {
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $steps = @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        $steps.Count | Should -Be 6
        $steps[0].State | Should -Be 'Done'
        $steps[1].State | Should -Be 'To do'
        @($steps[1].Buttons)[0].Action | Should -Be 'getbnet'
        $steps[2].State | Should -Be 'Waiting'
        $steps[3].State | Should -Be 'To do'
        $steps[4].State | Should -Be 'Waiting'
        $steps[5].State | Should -Be 'Waiting'
    }

    It 'moves on to the install and then the client once Battle.net is ready' {
        $folder = Join-Path $TestDrive 'bo4-panel'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $true; Base = ''; Error = '' } }
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-GameClientInstalled { $false }
        $steps = @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        $steps[1].State | Should -Be 'Done'
        $steps[2].State | Should -Be 'Done'
        $steps[4].State | Should -Be 'Done'
        $steps[5].State | Should -Be 'To do'
        @($steps[5].Buttons)[0].Action | Should -Be 'client'
    }

    It 'waits for the sign-in before it offers the install' {
        $folder = Join-Path $TestDrive 'bo4-signed-out'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = 'not signed in' } }
        Mock Get-CatalogGameFolder { $folder }
        $steps = @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        $steps[1].State | Should -Be 'Done'
        $steps[2].State | Should -Be 'To do'
        @($steps[2].Buttons).Count | Should -Be 2
        @($steps[2].Buttons)[1].Action | Should -Be 'checkbnet'
        $steps[4].State | Should -Be 'Waiting'
        @($steps[4].Buttons).Count | Should -Be 0
    }

    It 'can be pointed at an Agent of its own' {
        Mock Get-Process { throw 'a given Agent base must not look for a process' }
        $agent = Get-BattleNetAgent -AgentBase 'http://127.0.0.1:65000/' -Token 'given-token'
        $agent.Base | Should -Be 'http://127.0.0.1:65000'
        $agent.Token | Should -Be 'given-token'
    }

    It 'lists the steps instead of opening a window when there is no window' {
        Mock Write-Host { }
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $game = Get-CatalogGame -Id 'bo4'
        Show-Bo4SetupDialog -Game $game -Steps @(Get-Bo4SetupSteps -Game $game) | Should -Be ''
        Should -Invoke Write-Host -ParameterFilter { [string]$Object -match 'Battle.net installed' }
    }
}

Describe 'The Set up Black Ops 4 window' {
    BeforeAll {
        Add-Type -AssemblyName PresentationFramework
        Add-Type -AssemblyName PresentationCore

        # The window is built exactly as the app builds it (New-Bo4SetupWindow, no
        # ShowDialog), and these helpers read it back the way a user sees it.
        function Get-Bo4PanelElements {
            param($Root)
            $elements = [System.Collections.Generic.List[object]]::new()
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $queue.Enqueue($Root)
            while ($queue.Count -gt 0) {
                $node = $queue.Dequeue()
                if ($null -eq $node) { continue }
                $elements.Add($node)
                # The panel is Window.Content -> ScrollViewer.Content -> StackPanel, then
                # Border.Child and StackPanel/DockPanel/Grid.Children: walking those is
                # exactly the tree the app builds, without a template pass.
                foreach ($name in @('Content', 'Child')) {
                    $property = $node.PSObject.Properties[$name]
                    if ($null -ne $property -and $property.Value -is [System.Windows.DependencyObject]) { $queue.Enqueue($property.Value) }
                }
                $children = $node.PSObject.Properties['Children']
                if ($null -ne $children -and $null -ne $children.Value) {
                    foreach ($child in @($children.Value)) { if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) } }
                }
            }
            return $elements
        }

        function Get-Bo4PanelRow {
            param($Window, [string]$Id)
            $elements = Get-Bo4PanelElements -Root $Window
            $row = @($elements | Where-Object { $_.Tag -eq ('step:' + $Id) }) | Select-Object -First 1
            $state = @($elements | Where-Object { $_.Tag -eq ('state:' + $Id) }) | Select-Object -First 1
            $buttons = @()
            if ($row) { $buttons = @((Get-Bo4PanelElements -Root $row) | Where-Object { $_ -is [System.Windows.Controls.Button] }) }
            return [pscustomobject]@{ Row = $row; State = $state; Buttons = $buttons }
        }

        function Invoke-Bo4PanelButton {
            param($Button)
            $Button.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
        }

        function Get-Bo4PanelButton {
            param($Window, [string]$Tag = '', [string]$Name = '')
            $elements = Get-Bo4PanelElements -Root $Window
            $found = @($elements | Where-Object { $_ -is [System.Windows.Controls.Button] })
            if ($Tag) { $found = @($found | Where-Object { $_.Tag.Action -eq $Tag }) }
            if ($Name) { $found = @($found | Where-Object { $_.Name -eq $Name }) }
            return @($found)
        }
    }

    It 'constructs the Battle.net-missing state with the right row labels and actions' {
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            $window | Should -Not -BeNullOrEmpty
            $window.Title | Should -Be 'Set up Call of Duty: Black Ops 4'
            @((Get-Bo4PanelElements -Root $window) | Where-Object { $_.Tag -like 'step:*' }).Count | Should -Be 6

            (Get-Bo4PanelRow -Window $window -Id 'tool').State.Text | Should -Be 'Done'

            $battlenet = Get-Bo4PanelRow -Window $window -Id 'battlenet'
            $battlenet.State.Text | Should -Be 'To do'
            $battlenet.Buttons.Count | Should -Be 1
            $battlenet.Buttons[0].Content | Should -Be 'Install Battle.net'
            $battlenet.Buttons[0].Tag.Action | Should -Be 'getbnet'

            $session = Get-Bo4PanelRow -Window $window -Id 'session'
            $session.State.Text | Should -Be 'Waiting'
            $session.Buttons.Count | Should -Be 0

            $folder = Get-Bo4PanelRow -Window $window -Id 'folder'
            $folder.State.Text | Should -Be 'To do'
            $folder.Buttons[0].Content | Should -Be 'Choose folder'
            $folder.Buttons[0].Tag.Action | Should -Be 'folder'

            (Get-Bo4PanelRow -Window $window -Id 'install').State.Text | Should -Be 'Waiting'
            (Get-Bo4PanelRow -Window $window -Id 'install').Buttons.Count | Should -Be 0
            (Get-Bo4PanelRow -Window $window -Id 'client').State.Text | Should -Be 'Waiting'

            $fix = Get-Bo4PanelButton -Window $window -Tag 'bnetfix'
            $fix.Count | Should -Be 1
            $fix[0].Content | Should -Be 'Battle.net not working?'
            (Get-Bo4PanelButton -Window $window -Name 'Bo4SetupClose').Count | Should -Be 1
        } finally { $window.Close() }
    }

    It 'constructs the signed-out state with Open Battle.net and Check again' {
        $folder = Join-Path $TestDrive 'bo4-window-signedout'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = 'not signed in' } }
        Mock Get-CatalogGameFolder { $folder }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            (Get-Bo4PanelRow -Window $window -Id 'battlenet').State.Text | Should -Be 'Done'
            $session = Get-Bo4PanelRow -Window $window -Id 'session'
            $session.State.Text | Should -Be 'To do'
            @($session.Buttons | ForEach-Object { $_.Content }) -join '|' | Should -Be 'Open Battle.net|Check again'
            @($session.Buttons | ForEach-Object { $_.Tag.Action }) -join '|' | Should -Be 'openbnet|checkbnet'
            (Get-Bo4PanelRow -Window $window -Id 'folder').State.Text | Should -Be 'Done'
            (Get-Bo4PanelRow -Window $window -Id 'install').State.Text | Should -Be 'Waiting'
            (Get-Bo4PanelRow -Window $window -Id 'client').State.Text | Should -Be 'Waiting'
        } finally { $window.Close() }
    }

    It 'constructs the ready state with the client install as the next action' {
        $folder = Join-Path $TestDrive 'bo4-window-ready'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $true; Base = ''; Error = '' } }
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-GameClientInstalled { $false }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            (Get-Bo4PanelRow -Window $window -Id 'install').State.Text | Should -Be 'Done'
            $client = Get-Bo4PanelRow -Window $window -Id 'client'
            $client.State.Text | Should -Be 'To do'
            $client.Buttons.Count | Should -Be 1
            $client.Buttons[0].Content | Should -Be 'Install Project BO4 (Shield)'
            $client.Buttons[0].Tag.Action | Should -Be 'client'
        } finally { $window.Close() }
    }

    It 'hands each clicked row action back so the caller can run it' {
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $game = Get-CatalogGame -Id 'bo4'

        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            Invoke-Bo4PanelButton -Button (Get-Bo4PanelRow -Window $window -Id 'battlenet').Buttons[0]
            $global:Bo4SetupChoice | Should -Be 'getbnet'
        } finally { $window.Close() }

        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            Invoke-Bo4PanelButton -Button (Get-Bo4PanelRow -Window $window -Id 'folder').Buttons[0]
            $global:Bo4SetupChoice | Should -Be 'folder'
        } finally { $window.Close() }

        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            Invoke-Bo4PanelButton -Button (Get-Bo4PanelButton -Window $window -Tag 'bnetfix')[0]
            $global:Bo4SetupChoice | Should -Be 'bnetfix'
        } finally { $window.Close() }

        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            Invoke-Bo4PanelButton -Button (Get-Bo4PanelButton -Window $window -Name 'Bo4SetupClose')[0]
            $global:Bo4SetupChoice | Should -Be ''
        } finally { $window.Close() }
    }
}

Describe 'The panel actions move the rows on' {
    AfterEach { Stop-BattleNetGameWatch }

    It 'Check again turns the session row green against a live Agent' {
        $agent = Start-TestAgentServer
        try {
            Mock Test-BattleNetInstalled { $true }
            # The Agent is up and Battle.net's client says the account connected.
            $log = Join-Path $TestDrive 'client-signed-in.log'
            Set-Content -LiteralPath $log -Value @('D [UnifiedAuth] {Main} UAuth: begin loading: https://account.battle.net/login/en/login.app?app=app',
                                                    'I [BNLogin] {Main} Logged into Battle.net successfully. |bnet=1:0:5ae2f6f1')
            $session = Get-BattleNetSession -AgentBase $agent.Base -Token 'test-token' -LoginLogPath $log
            $session.SignedIn | Should -BeTrue
            $session.Running | Should -BeTrue
        } finally { Stop-TestAgentServer $agent }
    }

    It 'Check again keeps the session row To do while the client is on its log-in screen' {
        # The Agent answers with its own token whether or not anyone is signed in, which is
        # what used to turn step 3 Done under a player who was looking at the log-in screen.
        $agent = Start-TestAgentServer
        try {
            Mock Test-BattleNetInstalled { $true }
            $log = Join-Path $TestDrive 'client-at-login.log'
            Set-Content -LiteralPath $log -Value @('D [UnifiedAuth] {Main} UAuth: browser state changed: Login',
                                                    'D [UnifiedAuth] {Main} UAuth: begin loading: https://account.battle.net/login/en/login.app?app=app')
            $session = Get-BattleNetSession -AgentBase $agent.Base -Token 'test-token' -LoginLogPath $log
            $session.Running | Should -BeTrue
            $session.SignedIn | Should -BeFalse
            $session.Error | Should -Match 'log-in screen'
        } finally { Stop-TestAgentServer $agent }
    }

    It 'Check again reports a refused session as not signed in' {
        $agent = Start-TestAgentServer -DenySession
        try {
            Mock Test-BattleNetInstalled { $true }
            $session = Get-BattleNetSession -AgentBase $agent.Base -Token 'test-token'
            $session.SignedIn | Should -BeFalse
            $session.Running | Should -BeTrue
        } finally { Stop-TestAgentServer $agent }
    }

    It 'Choose folder saves the folder and the folder row turns Done' {
        $folder = Join-Path $TestDrive 'bo4-panel-folder'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $game = Get-CatalogGame -Id 'bo4'
        $null = Save-CatalogGameFolder -Id $game.Id -Folder ''
        Mock Show-CatalogFolderBrowser { $folder }
        Mock Test-BattleNetInstalled { $false }
        (Select-CatalogGameFolder -Game $game) | Should -Be $folder
        (Get-CatalogGameFolder -Id $game.Id) | Should -Be $folder
        $folderStep = @(Get-Bo4SetupSteps -Game $game | Where-Object { $_.Id -eq 'folder' })[0]
        $folderStep.State | Should -Be 'Done'
        $folderStep.Detail | Should -Match ([regex]::Escape($folder))
    }

    It 'Install Black Ops 4 with the stand-in Agent moves the install row on' {
        $folder = Join-Path $TestDrive 'bo4-panel-install'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(0.4, 1.0)
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-CatalogGameFolder { $folder }
            Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $true; Base = ''; Error = '' } }
            $game = Get-CatalogGame -Id 'bo4'
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'To do'

            $result = Invoke-BattleNetInstall -Game $game -GameFolder $folder -AgentBase $agent.Base -Token 'test-token'
            $result.State | Should -Be 'Watching'
            $null = Wait-TestGameWatch -Watch $result
            $result.Complete | Should -BeTrue
            # Nothing writes the game but Battle.net itself: the row stays To do until
            # the game is really there, then it turns Done and the client row opens up.
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'To do'
            [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
            $after = @(Get-Bo4SetupSteps -Game $game)
            $after[4].State | Should -Be 'Done'
            $after[5].State | Should -Be 'To do'
            @($after[5].Buttons)[0].Action | Should -Be 'client'
        } finally { Stop-TestAgentServer $agent }
    }

    It 'the recovery action asks first and changes nothing when told no' {
        Mock Read-Host { 'n' }
        { Reset-BattleNetAgent } | Should -Throw '*Nothing was changed*'
        Should -Invoke Read-Host -Times 1
    }
}

Describe 'The Black Ops 4 language choice' {
    AfterEach { Stop-BattleNetGameWatch }

    BeforeAll {
        Add-Type -AssemblyName PresentationFramework
        Add-Type -AssemblyName PresentationCore

        function Get-LocalePanelElements {
            param($Root)
            $elements = [System.Collections.Generic.List[object]]::new()
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $queue.Enqueue($Root)
            while ($queue.Count -gt 0) {
                $node = $queue.Dequeue()
                if ($null -eq $node) { continue }
                $elements.Add($node)
                foreach ($name in @('Content', 'Child')) {
                    $property = $node.PSObject.Properties[$name]
                    if ($null -ne $property -and $property.Value -is [System.Windows.DependencyObject]) { $queue.Enqueue($property.Value) }
                }
                $children = $node.PSObject.Properties['Children']
                if ($null -ne $children -and $null -ne $children.Value) {
                    foreach ($child in @($children.Value)) { if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) } }
                }
            }
            return $elements
        }
    }

    It 'offers Battle.net locale codes written the way Battle.net writes them' {
        $game = Get-CatalogGame -Id 'bo4'
        $languages = @(Get-BattleNetLanguageList -Game $game)
        $languages.Count | Should -BeGreaterThan 5
        foreach ($entry in $languages) {
            [string]$entry.Code | Should -Match '^[a-z]{2}[A-Z]{2}$'
            [string]$entry.Name | Should -Not -BeNullOrEmpty
        }
        @($languages | ForEach-Object { $_.Code }) | Should -Contain 'enUS'
        @($languages | Where-Object { [string]$_.Code -ceq 'enus' }).Count | Should -Be 0
        (Get-CatalogGameLocale -Game $game) | Should -Be 'enUS'
    }

    It 'offers exactly the languages Battle.net serves this game in' {
        # Battle.net's own product config for viper lists these as its display_locales; the
        # guide's generic TACT table also shows English (UK), which this game does not have.
        $game = Get-CatalogGame -Id 'bo4'
        $codes = @(Get-BattleNetLanguageList -Game $game | ForEach-Object { [string]$_.Code })
        ($codes -join ',') | Should -BeExactly 'enUS,zhTW,frFR,deDE,itIT,jaJP,koKR,plPL,ptBR,ruRU,esES,esMX'
        $codes | Should -Not -Contain 'enGB'
    }

    It 'remembers the language the player picks and shows it in the folder step' {
        $game = Get-CatalogGame -Id 'bo4'
        Save-CatalogGameLocale -Game $game -Locale 'deDE' | Should -BeTrue
        try {
            (Get-CatalogGameLocale -Game $game) | Should -Be 'deDE'
            Mock Test-BattleNetInstalled { $false }
            Mock Get-CatalogGameFolder { $null }
            $folderStep = @(Get-Bo4SetupSteps -Game $game | Where-Object { $_.Id -eq 'folder' })[0]
            $folderStep.Detail | Should -Match 'Language: deDE \(German\)'
        } finally {
            $null = Save-CatalogGameLocale -Game $game -Locale 'enUS'
        }
    }

    It 'never sends the lowercase code, and refuses anything Battle.net does not offer' {
        $game = Get-CatalogGame -Id 'bo4'
        # A hand-edited settings file (or a copied command line) may say "enus"; it is
        # accepted but stored the way Battle.net writes it, so the lowercase form can
        # never reach the Agent.
        Save-CatalogGameLocale -Game $game -Locale 'enus' | Should -BeTrue
        (Get-CatalogGameLocale -Game $game) | Should -Be 'enUS'
        (Get-CatalogGameLocale -Game $game) | Should -Not -BeExactly 'enus'
        { Save-CatalogGameLocale -Game $game -Locale 'xxXX' } | Should -Throw '*not a language*'
    }

    It 'sends the picked language in all three install fields' {
        $folder = Join-Path $TestDrive 'bo4-locale-body'
        $body = New-BattleNetInstallBody -Uid 'viper' -GameFolder $folder -Locale 'ruRU' -Region 'eu'
        ($body.Finalize.language -join ',') | Should -Be 'ruRU'
        $body.Finalize.selected_locale | Should -Be 'ruRU'
        $body.Finalize.selected_asset_locale | Should -Be 'ruRU'
    }

    It 'installs in the language chosen in the panel' {
        $folder = Join-Path $TestDrive 'bo4-locale-install'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(1.0)
        $game = Get-CatalogGame -Id 'bo4'
        try {
            $null = Save-CatalogGameLocale -Game $game -Locale 'frFR'
            Mock Test-BattleNetInstalled { $true }
            Mock Get-CatalogGameFolder { $folder }
            Mock Set-BattleNetProductLocale { $true }
            $result = Invoke-BattleNetInstall -Game $game -GameFolder $folder -AgentBase $agent.Base -Token 'test-token'
            $null = Wait-TestGameWatch -Watch $result
            $result.Complete | Should -BeTrue
            $result.Locale | Should -Be 'frFR'
            $final = @(Get-AgentRequests -Server $agent -Method 'POST' -Path '/install/viper')[-1]
            $sent = $final.Body | ConvertFrom-Json
            $sent.selected_locale | Should -Be 'frFR'
            ($sent.language -join ',') | Should -Be 'frFR'
            Should -Invoke Set-BattleNetProductLocale -ParameterFilter { $Locale -eq 'frFR' }
        } finally {
            Stop-TestAgentServer $agent
            $null = Save-CatalogGameLocale -Game $game -Locale 'enUS'
        }
    }

    It 'shows the picker in the panel and applies a change straight away' {
        $game = Get-CatalogGame -Id 'bo4'
        $null = Save-CatalogGameLocale -Game $game -Locale 'enUS'
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            $elements = Get-LocalePanelElements -Root $window
            $picker = @($elements | Where-Object { $_ -is [System.Windows.Controls.ComboBox] -and $_.Tag.Kind -eq 'locale' })
            $picker.Count | Should -Be 1
            $expectedItems = @(Get-BattleNetLanguageList -Game $game).Count
            $picker[0].Items.Count | Should -Be $expectedItems
            $picker[0].SelectedIndex | Should -Be 0
            $picker[0].SelectedItem | Should -Be 'English (US) (enUS)'

            $german = @(0..($picker[0].Items.Count - 1) | Where-Object { [string]$picker[0].Items[$_] -eq 'German (deDE)' })
            $german.Count | Should -Be 1
            $picker[0].SelectedIndex = $german[0]
            (Get-CatalogGameLocale -Game $game) | Should -Be 'deDE'
            $detail = @($elements | Where-Object { $_ -is [System.Windows.Controls.TextBlock] -and [string]$_.Text -like 'Pick an empty folder*' })[0]
            $detail.Text | Should -Match 'Language: deDE \(German\)'
        } finally {
            $window.Close()
            $null = Save-CatalogGameLocale -Game $game -Locale 'enUS'
        }
    }
}

Describe 'Installing Battle.net from step 2' {
    # Battle.net's own setup does the install: these tests stand in for its page, its
    # process and the executable it leaves behind, and check that the utility starts what
    # it finds without the player having to, and without ever blocking the window on the
    # way. Each mock builds its own paths, because a function's own locals ($exe, $wait)
    # shadow a test's variables.
    BeforeAll {
        # The wait polls through a DispatcherTimer; the type lives in WindowsBase.
        Add-Type -AssemblyName WindowsBase
    }

    AfterEach {
        Stop-BattleNetClientWait
    }

    # These tests are about the wait, not about finding or fetching the setup: every press
    # below says "nothing to download here", which is the route that opens the download page.
    BeforeEach {
        Mock Resolve-BattleNetSetup { '' }
    }

    It 'starts Battle.net from wherever the setup put it' {
        $exe = Join-Path $TestDrive 'BattleNetAuto\Battle.net.exe'
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $exe) -Force
        [IO.File]::WriteAllText($exe, 'placeholder')
        Mock Get-BattleNetExecutable { Join-Path $TestDrive 'BattleNetAuto\Battle.net.exe' }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'Battle.net' }
        Mock Open-BattleNetDownload { }
        Mock Start-Process { }
        $result = Start-BattleNetClientInstall
        $result.State | Should -Be 'Done'
        $result.Installed | Should -BeTrue
        $result.Started | Should -BeTrue
        $result.Timer | Should -BeNullOrEmpty
        Should -Invoke Start-Process -Times 1 -ParameterFilter { $FilePath -eq $exe }
        Should -Invoke Open-BattleNetDownload -Times 0
    }

    It 'returns at once instead of blocking while it watches for Battle.net' {
        Mock Get-BattleNetExecutable { '' }
        Mock Open-BattleNetDownload { }
        Mock Start-Process { }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $result = Start-BattleNetClientInstall -TimeoutSeconds 3
        $watch.Stop()
        # A blocking waiter would have watched for the client before returning (three
        # seconds here, quarter of an hour in the app): the wait is a timer, so the call
        # comes straight back and the window keeps painting.
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 2
        $result.State | Should -Be 'Waiting'
        $result.Started | Should -BeFalse
        $result.Timer | Should -Not -BeNullOrEmpty
        $result.Timer.IsEnabled | Should -BeTrue
        Should -Invoke Open-BattleNetDownload -Times 1
        Should -Invoke Start-Process -Times 0
    }

    It 'starts the client once the setup has closed and Battle.net is there' {
        $exe = Join-Path $TestDrive 'BattleNetAuto2\Battle.net.exe'
        Mock Open-BattleNetDownload { [IO.File]::WriteAllText((Join-Path $TestDrive 'BattleNetAuto2.installed'), 'installed') }
        Mock Get-BattleNetExecutable {
            if (Test-Path -LiteralPath (Join-Path $TestDrive 'BattleNetAuto2.installed')) { return (Join-Path $TestDrive 'BattleNetAuto2\Battle.net.exe') }
            return ''
        }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'Battle.net' }
        Mock Start-Process { }
        $wait = Start-BattleNetClientInstall
        $wait.State | Should -Be 'Waiting'
        Update-BattleNetClientWait
        $wait.State | Should -Be 'Done'
        $wait.Started | Should -BeTrue
        Test-BattleNetInstallWaiting | Should -BeFalse
        Should -Invoke Start-Process -Times 1 -ParameterFilter { $FilePath -eq $exe }
        Update-BattleNetClientWait
        Should -Invoke Start-Process -Times 1
    }

    It 'waits for the setup to close before it starts the client' {
        $exe = Join-Path $TestDrive 'BattleNetAuto3\Battle.net.exe'
        [IO.File]::WriteAllText((Join-Path $TestDrive 'BattleNetAuto3.setup'), 'running')
        Mock Open-BattleNetDownload { [IO.File]::WriteAllText((Join-Path $TestDrive 'BattleNetAuto3.installed'), 'installed') }
        Mock Get-BattleNetExecutable {
            if (Test-Path -LiteralPath (Join-Path $TestDrive 'BattleNetAuto3.installed')) { return (Join-Path $TestDrive 'BattleNetAuto3\Battle.net.exe') }
            return ''
        }
        Mock Get-BattleNetSetupProcess {
            if (Test-Path -LiteralPath (Join-Path $TestDrive 'BattleNetAuto3.setup')) { return @([pscustomobject]@{ Id = 7 }) }
            return @()
        }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'Battle.net' }
        Mock Start-Process { }
        $wait = Start-BattleNetClientInstall
        Update-BattleNetClientWait
        $wait.State | Should -Be 'Waiting'
        Should -Invoke Start-Process -Times 0
        Remove-Item -LiteralPath (Join-Path $TestDrive 'BattleNetAuto3.setup') -Force
        Update-BattleNetClientWait
        $wait.State | Should -Be 'Done'
        Should -Invoke Start-Process -Times 1 -ParameterFilter { $FilePath -eq $exe }
    }

    It 'cannot start a second wait while one is already running' {
        Mock Get-BattleNetExecutable { '' }
        Mock Open-BattleNetDownload { }
        Mock Start-Process { }
        $first = Start-BattleNetClientInstall
        $second = Start-BattleNetClientInstall
        Should -Invoke Open-BattleNetDownload -Times 1
        $second.State | Should -Be 'Waiting'
        [object]::ReferenceEquals($first, $second) | Should -BeTrue
    }

    It 'does not open a second Battle.net when it is already running' {
        Mock Get-BattleNetExecutable { Join-Path $TestDrive 'BattleNetAuto4\Battle.net.exe' }
        Mock Get-Process { @([pscustomobject]@{ Id = 4242; ProcessName = 'Battle.net' }) } -ParameterFilter { $Name -eq 'Battle.net' }
        Mock Start-Process { }
        $result = Start-BattleNetClientInstall
        $result.Installed | Should -BeTrue
        $result.Started | Should -BeTrue
        Should -Invoke Start-Process -Times 0
    }

    It 'ends cleanly when the setup never installs Battle.net' {
        Mock Get-BattleNetExecutable { '' }
        Mock Open-BattleNetDownload { }
        Mock Start-Process { }
        $wait = Start-BattleNetClientInstall -TimeoutSeconds 0
        Update-BattleNetClientWait
        $wait.State | Should -Be 'TimedOut'
        $wait.TimedOut | Should -BeTrue
        $wait.Started | Should -BeFalse
        Test-BattleNetInstallWaiting | Should -BeFalse
        Should -Invoke Start-Process -Times 0
    }

    It 'shows step 2 as Waiting with no Install button while the wait runs' {
        Mock Get-BattleNetExecutable { '' }
        Mock Open-BattleNetDownload { }
        Mock Test-BattleNetInstalled { $false }
        Mock Get-CatalogGameFolder { $null }
        $null = Start-BattleNetClientInstall
        $steps = @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        $steps[1].State | Should -Be 'Waiting'
        @($steps[1].Buttons).Count | Should -Be 0
        $steps[1].Detail | Should -Match 'Waiting for the Battle.net setup'
        $steps[2].State | Should -Be 'Waiting'
        $steps[2].Detail | Should -Match 'being installed'
    }

    It 'asks the open panel to refresh when the wait ends, and does nothing without one' {
        $global:Bo4SetupChoice = ''
        $global:Bo4SetupPanel = [pscustomobject]@{ IsVisible = $false; Closed = $false }
        $global:Bo4SetupPanel | Add-Member -MemberType ScriptMethod -Name Close -Value { $global:Bo4SetupPanel.Closed = $true }
        try {
            Update-Bo4SetupPanelAfterWait
            $global:Bo4SetupChoice | Should -Be ''
            $global:Bo4SetupPanel.Closed | Should -BeFalse
            $global:Bo4SetupPanel.IsVisible = $true
            Update-Bo4SetupPanelAfterWait
            $global:Bo4SetupChoice | Should -Be 'refresh'
            $global:Bo4SetupPanel.Closed | Should -BeTrue
        } finally {
            $global:Bo4SetupPanel = $null
            $global:Bo4SetupChoice = ''
        }
    }
}
Describe 'Watching the Black Ops 4 download' {
    # The game download lasts hours, so it is followed by a DispatcherTimer that only starts
    # a request and reads the one that already answered: no tick waits for the Agent. These
    # tests check that (a tick that blocked would freeze the window), the progress and text it
    # reports, and that it ends in every case: complete, handed over, timed out.
    BeforeAll {
        Add-Type -AssemblyName WindowsBase
        Add-Type -AssemblyName PresentationFramework
        Add-Type -AssemblyName PresentationCore

        function New-TestGameWatch {
            return [pscustomobject]@{ Ok = $true; State = ''; Complete = $false; HandedOver = $false; Percent = 0; Playable = $false
                PercentDetail = [double]0; Bytes = [double]0; BytesTotal = [double]0; Rate = [double]0; TimeLeft = ''; Paused = $false; LogLine = $null
                Folder = ''; Locale = 'enUS'; Error = ''; Base = ''; Uid = ''; Token = ''; WatchMinutes = 360
                StartedUtc = [DateTime]::UtcNow; Deadline = [DateTime]::UtcNow; Logged = -10; NextHeartbeatSeconds = 300; Failures = 0
                Poll = $null; Timer = $null }
        }

        function Get-PanelTextBlocks {
            param($Root)
            $blocks = [System.Collections.Generic.List[object]]::new()
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $queue.Enqueue($Root)
            while ($queue.Count -gt 0) {
                $node = $queue.Dequeue()
                if ($null -eq $node) { continue }
                if ($node -is [System.Windows.Controls.TextBlock]) { $blocks.Add($node) }
                foreach ($name in @('Content', 'Child')) {
                    $property = $node.PSObject.Properties[$name]
                    if ($null -ne $property -and $property.Value -is [System.Windows.DependencyObject]) { $queue.Enqueue($property.Value) }
                }
                $children = $node.PSObject.Properties['Children']
                if ($null -ne $children -and $null -ne $children.Value) {
                    foreach ($child in @($children.Value)) { if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) } }
                }
            }
            return $blocks
        }
    }

    AfterEach { Stop-BattleNetGameWatch }

    It 'returns at once instead of blocking while it watches the download' {
        $folder = Join-Path $TestDrive 'bo4-download-nowait'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(0.0)
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            $clock.Stop()
            # A blocking waiter would still be inside this call (hours, in the app): the watch
            # is a timer, so the Install press comes straight back to the panel.
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 2
            $result.State | Should -Be 'Watching'
            $result.Complete | Should -BeFalse
            $result.Timer | Should -Not -BeNullOrEmpty
            $result.Timer.IsEnabled | Should -BeTrue
            Test-BattleNetGameWatching | Should -BeTrue
        } finally { Stop-TestAgentServer $agent }
    }

    It 'never waits inside a tick, even when the Agent does not answer' {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try {
            $watch = New-TestGameWatch
            $null = Start-BattleNetGameWatch -Watch $watch -Base ('http://127.0.0.1:' + $listener.LocalEndpoint.Port) -Uid 'viper'
            $first = [Diagnostics.Stopwatch]::StartNew()
            Update-BattleNetGameWatch
            $first.Stop()
            $second = [Diagnostics.Stopwatch]::StartNew()
            Update-BattleNetGameWatch
            $second.Stop()
            # A blocking client (Invoke-RestMethod, its own timeout) would stall the window
            # right here; this only starts the request, so both ticks come straight back.
            $first.Elapsed.TotalSeconds | Should -BeLessThan 2
            $second.Elapsed.TotalSeconds | Should -BeLessThan 2
            $watch.State | Should -Be 'Watching'
            $watch.Poll | Should -Not -BeNullOrEmpty
        } finally { $listener.Stop() }
    }

    It 'shows the progress in step 5 as it moves, without rebuilding the panel' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        Mock Test-CatalogGameFolder { Test-Path -LiteralPath (Join-Path $TestDrive 'bo4-download-finished') }
        Mock Test-GameClientInstalled { $false }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        try {
            $watch = New-TestGameWatch
            $null = Start-BattleNetGameWatch -Watch $watch -Base 'http://127.0.0.1:1' -Uid 'viper'

            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Data = [pscustomobject]@{ progress = 0.42; playable = $true; download_complete = $false }; Error = '' })
            Update-BattleNetGameWatch
            $watch.Percent | Should -Be 42
            $progressText = @(Get-PanelTextBlocks -Root $window | Where-Object { [string]$_.Text -like 'Battle.net is downloading the game: 42% (playable)*' })
            $progressText.Count | Should -Be 1

            # While it downloads, step 5 is Waiting and has no button, so it cannot be queued twice.
            $steps = @(Get-Bo4SetupSteps -Game $game)
            $steps[4].State | Should -Be 'Waiting'
            @($steps[4].Buttons).Count | Should -Be 0
            $steps[4].Detail | Should -Match '42%'

            # The last answer ends the watch, and the panel built now shows the game as there.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Data = [pscustomobject]@{ progress = 1.0; playable = $true; download_complete = $true }; Error = '' })
            Update-BattleNetGameWatch
            $watch.State | Should -Be 'Complete'
            $watch.Complete | Should -BeTrue
            Test-BattleNetGameWatching | Should -BeFalse
            $watch.Timer | Should -BeNullOrEmpty

            [IO.File]::WriteAllText((Join-Path $TestDrive 'bo4-download-finished'), 'installed')
            $after = @(Get-Bo4SetupSteps -Game $game)
            $after[4].State | Should -Be 'Done'
            @($after[4].Buttons).Count | Should -Be 0
        } finally {
            $window.Close()
            $global:TestPollAnswers = $null
        }
    }

    It 'shows the sizes, the speed and the time left, not just a whole percent' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        Mock Test-CatalogGameFolder { $false }
        Mock Test-GameClientInstalled { $false }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $watch = New-TestGameWatch
        $null = Start-BattleNetGameWatch -Watch $watch -Base 'http://127.0.0.1:1' -Uid 'viper'
        try {
            # One of the answers this PC's own Agent gave mid-download: 7.1 GB of 152 GB, at
            # about 4 MB/s. The watch reads all of it, not only the fraction.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.04669387430067641; playable = $false; download_complete = $false; paused = $false
                    download_current = @(7098417913, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 35200 } })
            Update-BattleNetGameWatch
            $watch.PercentDetail | Should -Be 4.7
            $watch.Percent | Should -Be 5
            $watch.TimeLeft | Should -Be '9h 47m left'
            (Get-BattleNetDownloadStatus -Watch $watch) | Should -Be '4.7% - 6.61 GB of 141.6 GB - 3.93 MB/s - 9h 47m left'
            @(Get-Bo4SetupSteps -Game $game)[4].Detail | Should -Match 'downloading the game: 4\.7% - 6\.61 GB of 141\.6 GB'

            # Between download phases the rate is zero and the Agent's estimate is
            # nonsense (it said 167 days here), so no time left is shown at all.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.04685995681342122; playable = $false; download_complete = $false; paused = $false
                    download_current = @(7123602875, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 0; write_rate = 0; estimated_time_in_sec = 14490878 } })
            Update-BattleNetGameWatch
            $watch.TimeLeft | Should -Be ''
            (Get-BattleNetDownloadStatus -Watch $watch) | Should -Not -Match 'left'
        } finally { $global:TestPollAnswers = $null }
    }

    It 'keeps one moving line in the activity log instead of a line a second' {
        Add-Type -AssemblyName PresentationFramework
        $saved = @{ Box = $global:OutputBox; Entries = $global:LogEntries; Filter = $global:LogFilter
            Auto = $global:LogAutoScroll; Max = $global:LogMaxLines }
        $global:OutputBox = New-Object System.Windows.Controls.RichTextBox
        $global:LogEntries = [System.Collections.Generic.List[object]]::new()
        $global:LogFilter = 'all'; $global:LogAutoScroll = $false; $global:LogMaxLines = 5000
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $watch = New-TestGameWatch
        $null = Start-BattleNetGameWatch -Watch $watch -Base 'http://127.0.0.1:1' -Uid 'viper'
        try {
            foreach ($answer in @(0.0466, 0.0481, 0.0502)) {
                $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                    Data = [pscustomobject]@{ progress = $answer; playable = $false; download_complete = $false
                        download_current = @([long]($answer * 152032150462), 0, 0); download_total = @(152032150462, 0, 0)
                        download_rate = 4117477; estimated_time_in_sec = 35200 } })
                Update-BattleNetGameWatch
            }
            # Three ticks, one line: the same paragraph is rewritten, so a long download does
            # not scroll the log away under a line a second.
            $global:LogEntries.Count | Should -Be 1
            $documentText = ([System.Windows.Documents.TextRange]::new($global:OutputBox.Document.ContentStart, $global:OutputBox.Document.ContentEnd)).Text
            ([regex]::Matches($documentText, 'Install progress:')).Count | Should -Be 1
            $documentText | Should -Match '7\.11 GB of 141\.6 GB'
            $global:LogEntries[0].Text | Should -Match '^Install progress: 5% \(7\.11 GB of 141\.6 GB - 3\.93 MB/s - 9h 47m left\)$'

            # An answer with only the fraction reads the way the reference tool printed it.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.42; playable = $false; download_complete = $false } })
            Update-BattleNetGameWatch
            $global:LogEntries.Count | Should -Be 1
            $global:LogEntries[0].Text | Should -Be 'Install progress: 42%'
        } finally {
            Stop-BattleNetGameWatch
            $global:TestPollAnswers = $null
            $global:OutputBox = $saved.Box; $global:LogEntries = $saved.Entries; $global:LogFilter = $saved.Filter
            $global:LogAutoScroll = $saved.Auto; $global:LogMaxLines = $saved.Max
        }
    }

    It 'picks up a download Battle.net already has going when the panel opens' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        Mock Test-CatalogGameFolder { $false }
        Mock Test-GameClientInstalled { $false }
        Mock Get-BattleNetAgent { [pscustomobject]@{ Base = 'http://127.0.0.1:1'; Port = 0; Token = 'test-token'; ProcessId = 0; Owned = $false; AgentPath = ''; LogDirectory = '' } }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        $global:Bo4SetupPanel = $window
        try {
            # Before anything is pressed, step 5 only offers Install: no watch, plain text.
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'To do'
            $null = Start-Bo4DownloadAdopt -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
            $global:Bo4DownloadAdopt | Should -Not -BeNullOrEmpty

            # /game/viper: not installed and not finished. /install/viper: 44.7 GB of 152 GB
            # already on disk - the download an earlier session queued is still running.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ installed = $false; download_complete = $false; local_version = '' } })
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.316; playable = $false; download_complete = $false; paused = $false
                    download_current = @(48000000000, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 25200 } })
            for ($tick = 0; $tick -lt 8 -and $null -eq $global:BattleNetGameWatch; $tick++) { Update-Bo4DownloadAdopt }

            # The check handed over to the real watch, and step 5 says Waiting from now on.
            Test-BattleNetGameWatching | Should -BeTrue
            $global:Bo4DownloadAdopt | Should -BeNullOrEmpty
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'Waiting'
            @(@(Get-Bo4SetupSteps -Game $game)[4].Buttons).Count | Should -Be 0

            # And that watch shows the same live line an Install press would have shown.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.316; playable = $false; download_complete = $false; paused = $false
                    download_current = @(48000000000, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 25200 } })
            Update-BattleNetGameWatch
            Format-BattleNetProgressLine -Watch $global:BattleNetGameWatch | Should -Be 'Install progress: 31.6% (44.7 GB of 141.6 GB - 3.93 MB/s - 7h 00m left)'
            @(Get-Bo4SetupSteps -Game $game)[4].Detail | Should -Match 'downloading the game: 31\.6%'
        } finally {
            $global:TestPollAnswers = $null
            $window.Close()
        }
    }

    It 'shows the live progress when the exe is in the folder but Battle.net keeps downloading' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        # Battle.net writes BlackOps4.exe long before the download is done.
        Mock Test-CatalogGameFolder { $true }
        Mock Test-GameClientInstalled { $false }
        Mock Get-BattleNetAgent { [pscustomobject]@{ Base = 'http://127.0.0.1:1'; Port = 0; Token = 'test-token'; ProcessId = 0; Owned = $false; AgentPath = ''; LogDirectory = '' } }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        $global:Bo4SetupPanel = $window
        try {
            # The row would say Done on its own, because the exe is already in the folder;
            # Battle.net's own record says otherwise.
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'Done'
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ installed = $false; download_complete = $false; local_version = '' } })
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.316; playable = $false; download_complete = $false; paused = $false
                    download_current = @(48000000000, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 25200 } })
            $null = Start-Bo4DownloadAdopt -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
            for ($tick = 0; $tick -lt 8 -and $null -eq $global:BattleNetGameWatch; $tick++) { Update-Bo4DownloadAdopt }

            Test-BattleNetGameWatching | Should -BeTrue
            # The watch reads the same answer next, and its line replaces "Done".
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.316; playable = $false; download_complete = $false; paused = $false
                    download_current = @(48000000000, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 25200 } })
            Update-BattleNetGameWatch
            $steps = @(Get-Bo4SetupSteps -Game $game)
            $steps[4].State | Should -Be 'Waiting'
            $steps[4].Detail | Should -Match 'downloading the game: 31\.6%'
            @($steps[4].Buttons).Count | Should -Be 0
        } finally {
            $global:TestPollAnswers = $null
            $window.Close()
        }
    }

    It 'waits to install the client until Battle.net has finished downloading' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        # Battle.net writes the game's own exe into the folder long before the download ends.
        Mock Test-CatalogGameFolder { $true }
        Mock Test-GameClientInstalled { $false }
        Mock Get-BattleNetAgent { [pscustomobject]@{ Base = 'http://127.0.0.1:1'; Port = 0; Token = 'test-token'; ProcessId = 0; Owned = $false; AgentPath = ''; LogDirectory = '' } }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        $global:Bo4SetupPanel = $window
        try {
            # The exe alone would make the row offer the client while 140 GB are still coming.
            @(Get-Bo4SetupSteps -Game $game)[5].State | Should -Be 'To do'
            @(@(Get-Bo4SetupSteps -Game $game)[5].Buttons).Count | Should -Be 1

            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ installed = $false; download_complete = $false; local_version = '' } })
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0.316; playable = $false; download_complete = $false; paused = $false
                    download_current = @(48000000000, 0, 0); download_total = @(152032150462, 0, 0)
                    download_rate = 4117477; estimated_time_in_sec = 25200 } })
            $null = Start-Bo4DownloadAdopt -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
            for ($tick = 0; $tick -lt 8 -and $null -eq $global:BattleNetGameWatch; $tick++) { Update-Bo4DownloadAdopt }
            Test-BattleNetGameWatching | Should -BeTrue

            # While the download runs the client waits, with no button to press.
            $steps = @(Get-Bo4SetupSteps -Game $game)
            $steps[5].State | Should -Be 'Waiting'
            @($steps[5].Buttons).Count | Should -Be 0
            $steps[5].Detail | Should -Match 'once Battle.net has finished downloading the game'

            # Once it has finished the row turns To do and offers the client again.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 1.0; playable = $true; download_complete = $true } })
            Update-BattleNetGameWatch
            $after = @(Get-Bo4SetupSteps -Game $game)
            $after[5].State | Should -Be 'To do'
            @($after[5].Buttons).Count | Should -Be 1
            @($after[5].Buttons)[0].Label | Should -Be 'Install Project BO4 (Shield)'
        } finally {
            $global:TestPollAnswers = $null
            $global:Bo4SetupOfferClient = $false
            $window.Close()
        }
    }

    It 'leaves the Install button alone when nothing is downloading' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        Mock Test-CatalogGameFolder { $false }
        Mock Test-GameClientInstalled { $false }
        Mock Get-BattleNetAgent { [pscustomobject]@{ Base = 'http://127.0.0.1:1'; Port = 0; Token = 'test-token'; ProcessId = 0; Owned = $false; AgentPath = ''; LogDirectory = '' } }
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestPollAnswers = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestPollAnswers.Dequeue() }
        $game = Get-CatalogGame -Id 'bo4'
        $window = New-Bo4SetupWindow -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
        $global:Bo4SetupPanel = $window
        try {
            # /game/viper says the product is already installed: there is nothing to follow.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ installed = $true; download_complete = $true; local_version = '1.23.5.27458377' } })
            $null = Start-Bo4DownloadAdopt -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
            for ($tick = 0; $tick -lt 8 -and $null -ne $global:Bo4DownloadAdopt; $tick++) { Update-Bo4DownloadAdopt }
            $global:Bo4DownloadAdopt | Should -BeNullOrEmpty
            $global:BattleNetGameWatch | Should -BeNullOrEmpty

            # A product that was only queued (0% and no bytes) is left to the button too, so a
            # dead queue cannot make step 5 look busy for ever.
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ installed = $false; download_complete = $false; local_version = '' } })
            $global:TestPollAnswers.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Error = ''
                Data = [pscustomobject]@{ progress = 0; playable = $false; download_complete = $false; paused = $false } })
            $null = Start-Bo4DownloadAdopt -Game $game -Steps @(Get-Bo4SetupSteps -Game $game)
            for ($tick = 0; $tick -lt 8 -and $null -ne $global:Bo4DownloadAdopt; $tick++) { Update-Bo4DownloadAdopt }
            $global:Bo4DownloadAdopt | Should -BeNullOrEmpty
            $global:BattleNetGameWatch | Should -BeNullOrEmpty
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'To do'
        } finally {
            $global:TestPollAnswers = $null
            $window.Close()
        }
    }

    It 'hands the install over after five failed polls instead of watching for ever' {
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        Mock Complete-BattleNetProgressPoll { [pscustomobject]@{ Ok = $false; Status = 0; Data = $null; Error = 'connection refused' } }
        $watch = New-TestGameWatch
        $null = Start-BattleNetGameWatch -Watch $watch -Base 'http://127.0.0.1:1' -Uid 'viper'
        for ($tick = 0; $tick -lt 4; $tick++) { Update-BattleNetGameWatch }
        $watch.State | Should -Be 'Watching'
        $watch.Failures | Should -Be 4
        Update-BattleNetGameWatch
        $watch.State | Should -Be 'HandedOver'
        $watch.HandedOver | Should -BeTrue
        $watch.Error | Should -Match 'connection refused'
        Test-BattleNetGameWatching | Should -BeFalse
    }

    It 'ends cleanly when the watch runs out, leaving step 5 back at To do' {
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Get-CatalogGameFolder { 'C:\BO4-download-test' }
        Mock Test-CatalogGameFolder { $false }
        Mock Test-GameClientInstalled { $false }
        $game = Get-CatalogGame -Id 'bo4'
        $watch = New-TestGameWatch
        $null = Start-BattleNetGameWatch -Watch $watch -Base 'http://127.0.0.1:1' -Uid 'viper'
        $watch.Deadline = [DateTime]::UtcNow.AddSeconds(-1)
        Update-BattleNetGameWatch
        $watch.State | Should -Be 'TimedOut'
        $watch.HandedOver | Should -BeTrue
        $watch.Timer | Should -BeNullOrEmpty
        Test-BattleNetGameWatching | Should -BeFalse
        $steps = @(Get-Bo4SetupSteps -Game $game)
        $steps[4].State | Should -Be 'To do'
        @($steps[4].Buttons).Count | Should -Be 1
        @($steps[4].Buttons)[0].Label | Should -Be 'Install Black Ops 4'
    }

    It 'queues the game only once when Install is pressed twice' {
        $folder = Join-Path $TestDrive 'bo4-download-twice'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(0.0)
        try {
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $first = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            $second = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            [object]::ReferenceEquals($first, $second) | Should -BeTrue
            @(Get-AgentRequests $agent 'POST' '/install').Count | Should -Be 1
            @(Get-AgentRequests $agent 'POST' '/update/viper').Count | Should -Be 1
        } finally { Stop-TestAgentServer $agent }
    }
}
Describe 'Offering the Project BO4 client after the download' {
    # The offer is the question step 6's button asks, asked by itself once Battle.net has
    # finished. The watch only sets a flag; the question itself runs in the panel's own loop,
    # so it never opens inside the timer's tick (which must return at once).
    BeforeAll {
        Add-Type -AssemblyName WindowsBase

        function New-OfferTestWatch {
            return [pscustomobject]@{ Ok = $true; State = ''; Complete = $false; HandedOver = $false; Percent = 0; Playable = $false
                PercentDetail = [double]0; Bytes = [double]0; BytesTotal = [double]0; Rate = [double]0; TimeLeft = ''; Paused = $false; LogLine = $null
                Folder = ''; Locale = 'enUS'; Error = ''; Base = ''; Uid = ''; Token = ''; WatchMinutes = 360
                StartedUtc = [DateTime]::UtcNow; Deadline = [DateTime]::UtcNow; Logged = -10; NextHeartbeatSeconds = 300; Failures = 0
                Poll = $null; Timer = $null }
        }
    }

    AfterEach {
        Stop-BattleNetGameWatch
        $global:Bo4SetupOfferClient = $false
        $global:TestOfferPolls = $null
        $global:TestPanelChoices = $null
    }

    It 'asks whether the client goes in now, and installs it when the answer is yes' {
        $folder = Join-Path $TestDrive 'bo4-offer-yes'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-GameClientInstalled { $false }
        Mock Read-Host { '' }
        Mock Install-GameClient { }
        Request-Bo4ClientInstall -Game (Get-CatalogGame -Id 'bo4') | Should -BeTrue
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like '*is downloaded. Install Project BO4 (Shield) now?*' }
        Should -Invoke Install-GameClient -Times 1 -Exactly -ParameterFilter { $GameId -eq 'bo4' -and $ClientId -eq 'shield' }
    }

    It 'installs nothing when the answer is no, leaving step 6 there to press' {
        $folder = Join-Path $TestDrive 'bo4-offer-no'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-GameClientInstalled { $false }
        Mock Read-Host { 'n' }
        Mock Install-GameClient { }
        Request-Bo4ClientInstall -Game (Get-CatalogGame -Id 'bo4') | Should -BeFalse
        Should -Invoke Read-Host -Times 1 -Exactly
        Should -Invoke Install-GameClient -Times 0
    }

    It 'asks nothing when the client is already there' {
        $folder = Join-Path $TestDrive 'bo4-offer-installed'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-GameClientInstalled { $true }
        Mock Read-Host { '' }
        Mock Install-GameClient { }
        Request-Bo4ClientInstall -Game (Get-CatalogGame -Id 'bo4') | Should -BeFalse
        Should -Invoke Read-Host -Times 0
        Should -Invoke Install-GameClient -Times 0
    }

    It 'asks nothing when the download did not put the game in the folder' {
        $folder = Join-Path $TestDrive 'bo4-offer-no-game'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Mock Get-CatalogGameFolder { $folder }
        Mock Read-Host { '' }
        Mock Install-GameClient { }
        Request-Bo4ClientInstall -Game (Get-CatalogGame -Id 'bo4') | Should -BeFalse
        Should -Invoke Read-Host -Times 0
        Should -Invoke Install-GameClient -Times 0
    }

    It 'the watch sets the offer when the download finished, not when it was handed over' {
        Mock Start-BattleNetProgressPoll { [pscustomobject]@{ Request = $null; Async = $null; Call = $null; Deadline = [DateTime]::UtcNow.AddSeconds(20) } }
        $global:TestOfferPolls = [System.Collections.Generic.Queue[object]]::new()
        Mock Complete-BattleNetProgressPoll { $global:TestOfferPolls.Dequeue() }

        # Battle.net took the install over: the download continues there, so nothing is
        # offered here (the game is not on disk yet).
        $handed = New-OfferTestWatch
        $null = Start-BattleNetGameWatch -Watch $handed -Base 'http://127.0.0.1:1' -Uid 'viper'
        $global:TestOfferPolls.Enqueue([pscustomobject]@{ Ok = $false; Status = 403; Data = $null; Error = 'taken over' })
        Update-BattleNetGameWatch
        $handed.State | Should -Be 'HandedOver'
        $global:Bo4SetupOfferClient | Should -BeFalse

        # A finished download offers the client.
        $finished = New-OfferTestWatch
        $null = Start-BattleNetGameWatch -Watch $finished -Base 'http://127.0.0.1:1' -Uid 'viper'
        $global:TestOfferPolls.Enqueue([pscustomobject]@{ Ok = $true; Status = 200; Data = [pscustomobject]@{ progress = 1.0; playable = $true; download_complete = $true }; Error = '' })
        Update-BattleNetGameWatch
        $finished.State | Should -Be 'Complete'
        $global:Bo4SetupOfferClient | Should -BeTrue
    }

    It 'asks from the panel loop after the watch asked for a refresh, not inside the tick' {
        $folder = Join-Path $TestDrive 'bo4-offer-loop'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Test-GameClientInstalled { $false }
        Mock Read-Host { '' }
        Mock Install-GameClient { }
        $global:TestPanelChoices = [System.Collections.Generic.Queue[string]]::new()
        $global:TestPanelChoices.Enqueue('refresh')
        $global:TestPanelChoices.Enqueue('')
        Mock Show-Bo4SetupDialog {
            if ($global:TestPanelChoices.Count -gt 0) {
                $next = $global:TestPanelChoices.Dequeue()
                # What the watch does when Battle.net finishes: it sets the offer and closes
                # the panel, and that close is what this 'refresh' choice stands for.
                if ($next -eq 'refresh') { $global:Bo4SetupOfferClient = $true }
                return $next
            }
            return ''
        }
        Invoke-Bo4Setup -Game (Get-CatalogGame -Id 'bo4')
        Should -Invoke Show-Bo4SetupDialog -Times 2 -Exactly
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like '*is downloaded. Install Project BO4 (Shield) now?*' }
        Should -Invoke Install-GameClient -Times 1 -Exactly
        # The offer is one-shot: the flag is spent by the question.
        $global:Bo4SetupOfferClient | Should -BeFalse
    }
}
Describe "Getting Battle.net's setup" {
    # A browser only saves an installer, so step 2 used to wait on a file nobody had run. The
    # utility now fetches Battle.net's own setup (after checking it is Blizzard's), or uses a
    # copy already in Downloads, and runs it - and still picks up a setup the player starts.
    BeforeAll {
        Add-Type -AssemblyName WindowsBase

        function New-SetupFixture {
            param([string]$Folder, [string]$Name = 'Battle.net-Setup.exe', [int]$Megabytes = 2)
            $null = New-Item -ItemType Directory -Path $Folder -Force
            $path = Join-Path $Folder $Name
            [IO.File]::WriteAllBytes($path, (New-Object byte[] ($Megabytes * 1MB)))
            return $path
        }
    }

    AfterEach {
        Stop-BattleNetClientWait
        Stop-BattleNetGameWatch
    }

    It 'finds the newest complete setup a browser left in Downloads' {
        $folder = Join-Path $TestDrive 'bnet-downloads'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $older = New-SetupFixture -Folder $folder -Name 'Battle.net-Setup.exe'
        [IO.File]::SetLastWriteTimeUtc($older, [DateTime]::UtcNow.AddHours(-3))
        $newer = New-SetupFixture -Folder $folder -Name 'Battle.net-Setup (1).exe'
        [IO.File]::SetLastWriteTimeUtc($newer, [DateTime]::UtcNow)
        (Find-BattleNetSetupDownload -Folders @($folder)) | Should -Be $newer
        # Only a recent one counts when the wait is looking for what just arrived.
        (Find-BattleNetSetupDownload -Folders @($folder) -SinceUtc ([DateTime]::UtcNow.AddHours(-1))) | Should -Be $newer
        (Find-BattleNetSetupDownload -Folders @($folder) -SinceUtc ([DateTime]::UtcNow.AddMinutes(5))) | Should -Be ''
    }

    It 'ignores a setup that is still downloading, and one that is not the setup' {
        $folder = Join-Path $TestDrive 'bnet-downloads-partial'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $partial = New-SetupFixture -Folder $folder -Name 'Battle.net-Setup.exe'
        # Chrome and Edge add .crdownload, Firefox adds .part: both mean it is not whole yet.
        [IO.File]::WriteAllText($partial + '.crdownload', 'still coming')
        (Find-BattleNetSetupDownload -Folders @($folder)) | Should -Be ''
        Remove-Item -LiteralPath ($partial + '.crdownload') -Force
        [IO.File]::WriteAllText($partial + '.part', 'still coming')
        (Find-BattleNetSetupDownload -Folders @($folder)) | Should -Be ''
        Remove-Item -LiteralPath ($partial + '.part') -Force
        (Find-BattleNetSetupDownload -Folders @($folder)) | Should -Be $partial
        # A 40 KB stub is not a 4.7 MB setup.
        $stub = Join-Path $folder 'Battle.net-Setup-stub.exe'
        [IO.File]::WriteAllBytes($stub, (New-Object byte[] 40960))
        [IO.File]::SetLastWriteTimeUtc($partial, [DateTime]::UtcNow.AddMinutes(-5))
        (Find-BattleNetSetupDownload -Folders @($folder)) | Should -Be $partial
        (Find-BattleNetSetupDownload -Folders @(Join-Path $TestDrive 'no-such-folder')) | Should -Be ''
    }

    It 'only trusts a setup signed by Blizzard' {
        $path = New-SetupFixture -Folder (Join-Path $TestDrive 'bnet-signed') -Megabytes 1
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Blizzard Entertainment, Inc., O=Blizzard Entertainment, Inc., C=US' } }
        }
        (Test-BattleNetSetupSignature -Path $path).Ok | Should -BeTrue
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Somebody Else, C=US' } }
        }
        $other = Test-BattleNetSetupSignature -Path $path
        $other.Ok | Should -BeFalse
        $other.Error | Should -Match 'Somebody Else'
        Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = 'NotSigned'; SignerCertificate = $null } }
        (Test-BattleNetSetupSignature -Path $path).Ok | Should -BeFalse
    }

    It 'downloads the setup itself and drops it again if it is not Blizzard signed' {
        $destination = Join-Path $TestDrive 'codhq-bnet\Battle.net-Setup.exe'
        Mock Invoke-ResumableDownload { [IO.File]::WriteAllBytes($Destination, (New-Object byte[] 2048)); 2048 }
        Mock Test-BattleNetSetupSignature { [pscustomobject]@{ Ok = $true; Status = 'Valid'; Signer = 'CN=Blizzard Entertainment'; Error = '' } }
        (Save-BattleNetSetup -Destination $destination) | Should -Be $destination
        Test-Path -LiteralPath $destination | Should -BeTrue

        Mock Test-BattleNetSetupSignature { [pscustomobject]@{ Ok = $false; Status = 'HashMismatch'; Signer = ''; Error = 'its signature is HashMismatch' } }
        (Save-BattleNetSetup -Destination $destination) | Should -Be ''
        Test-Path -LiteralPath $destination | Should -BeFalse
        Should -Invoke Invoke-ResumableDownload -Times 2 -Exactly
    }

    It 'opens the download page instead when the setup cannot be fetched' {
        Mock Invoke-ResumableDownload { throw 'no network' }
        (Save-BattleNetSetup -Destination (Join-Path $TestDrive 'codhq-bnet\Battle.net-Setup.exe')) | Should -Be ''
    }

    It 'runs the setup once, and never a second copy while one is running' {
        $path = New-SetupFixture -Folder (Join-Path $TestDrive 'bnet-run') -Megabytes 1
        Mock Test-BattleNetSetupSignature { [pscustomobject]@{ Ok = $true; Status = 'Valid'; Signer = 'CN=Blizzard Entertainment'; Error = '' } }
        Mock Get-BattleNetSetupProcess { @() }
        Mock Start-Process { }
        $run = Start-BattleNetSetup -Path $path
        $run.Started | Should -BeTrue
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq $path }

        Mock Get-BattleNetSetupProcess { @([pscustomobject]@{ Id = 99 }) }
        $second = Start-BattleNetSetup -Path $path
        $second.Started | Should -BeFalse
        $second.AlreadyRunning | Should -BeTrue
        Should -Invoke Start-Process -Times 1 -Exactly
    }

    It 'does not run a setup that is not Blizzard signed' {
        $path = New-SetupFixture -Folder (Join-Path $TestDrive 'bnet-unsigned') -Megabytes 1
        Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = 'NotSigned'; SignerCertificate = $null } }
        Mock Get-BattleNetSetupProcess { @() }
        Mock Start-Process { }
        $run = Start-BattleNetSetup -Path $path
        $run.Started | Should -BeFalse
        $run.Error | Should -Match 'not Battle\.net.s signed setup'
        Should -Invoke Start-Process -Times 0
    }

    It 'step 2 runs the setup it downloads instead of only opening a page' {
        $path = Join-Path $TestDrive 'codhq-bnet\Battle.net-Setup.exe'
        Mock Get-BattleNetExecutable { '' }
        Mock Resolve-BattleNetSetup { $path }
        Mock Start-BattleNetSetup { [pscustomobject]@{ Started = $true; AlreadyRunning = $false; Path = $path; Error = '' } }
        Mock Open-BattleNetDownload { }
        $result = Start-BattleNetClientInstall
        $result.State | Should -Be 'Waiting'
        $result.SetupPath | Should -Be $path
        $result.SetupStarted | Should -BeTrue
        Should -Invoke Start-BattleNetSetup -Times 1 -Exactly -ParameterFilter { $Path -eq $path }
        Should -Invoke Open-BattleNetDownload -Times 0
    }

    It 'step 2 opens the download page when neither a download nor a downloaded setup is there' {
        Mock Get-BattleNetExecutable { '' }
        Mock Resolve-BattleNetSetup { '' }
        Mock Start-BattleNetSetup { [pscustomobject]@{ Started = $false; AlreadyRunning = $false; Path = ''; Error = 'nothing' } }
        Mock Open-BattleNetDownload { }
        $result = Start-BattleNetClientInstall
        $result.State | Should -Be 'Waiting'
        $result.SetupPath | Should -Be ''
        Should -Invoke Open-BattleNetDownload -Times 1 -Exactly
    }

    It 'starts a setup the browser downloads while the wait is running, and only once' {
        $path = Join-Path $TestDrive 'bnet-late\Battle.net-Setup.exe'
        Mock Get-BattleNetExecutable { '' }
        Mock Resolve-BattleNetSetup { '' }
        Mock Open-BattleNetDownload { }
        Mock Find-BattleNetSetupDownload { Join-Path $TestDrive 'bnet-late\Battle.net-Setup.exe' }
        Mock Start-BattleNetSetup { [pscustomobject]@{ Started = $true; AlreadyRunning = $false; Path = $path; Error = '' } }
        $wait = Start-BattleNetClientInstall
        $wait.State | Should -Be 'Waiting'
        Update-BattleNetClientWait
        $wait.SetupPath | Should -Be $path
        Should -Invoke Start-BattleNetSetup -Times 1 -Exactly -ParameterFilter { $Path -eq $path }
        Update-BattleNetClientWait
        Update-BattleNetClientWait
        Should -Invoke Start-BattleNetSetup -Times 1 -Exactly
    }

    It 'does not start a second setup when one is already running' {
        Mock Get-BattleNetExecutable { '' }
        Mock Resolve-BattleNetSetup { '' }
        Mock Open-BattleNetDownload { }
        Mock Find-BattleNetSetupDownload { Join-Path $TestDrive 'bnet-late\Battle.net-Setup.exe' }
        Mock Get-BattleNetSetupProcess { @([pscustomobject]@{ Id = 12 }) }
        Mock Start-BattleNetSetup { [pscustomobject]@{ Started = $false; AlreadyRunning = $true; Path = ''; Error = '' } }
        $wait = Start-BattleNetClientInstall
        Update-BattleNetClientWait
        Should -Invoke Start-BattleNetSetup -Times 0
        $wait.SetupPath | Should -Be ''
    }
}

Describe 'Keeping a finished download offer while the panel is closed' {
    # The watch sets the offer and closes the panel; if no panel was open, the offer used to
    # be cleared by the next Invoke-Bo4Setup and the question was never asked.
    AfterEach {
        Stop-BattleNetGameWatch
        $global:Bo4SetupOfferClient = $false
    }

    It 'asks when the panel is opened, before it is shown' {
        $folder = Join-Path $TestDrive 'bo4-offer-closed'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'BlackOps4.exe'), 'placeholder')
        Mock Get-CatalogGameFolder { $folder }
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Test-GameClientInstalled { $false }
        $global:TestOrder = [System.Collections.Generic.List[string]]::new()
        Mock Read-Host { $global:TestOrder.Add('prompt'); '' }
        Mock Install-GameClient { }
        Mock Show-Bo4SetupDialog { $global:TestOrder.Add('panel'); '' }
        # The download finished while no panel was open: the watch set the offer and went on.
        $global:Bo4SetupOfferClient = $true
        Invoke-Bo4Setup -Game (Get-CatalogGame -Id 'bo4')
        $global:TestOrder -join ',' | Should -Be 'prompt,panel'
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like '*is downloaded. Install Project BO4 (Shield) now?*' }
        Should -Invoke Install-GameClient -Times 1 -Exactly
        $global:Bo4SetupOfferClient | Should -BeFalse
        $global:TestOrder = $null
    }

    It 'does not ask again after it has been answered' {
        Mock Get-CatalogGameFolder { Join-Path $TestDrive 'nowhere' }
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; SignedIn = $true; Running = $true; Error = '' } }
        Mock Read-Host { '' }
        Mock Install-GameClient { }
        Mock Show-Bo4SetupDialog { '' }
        $global:Bo4SetupOfferClient = $false
        Invoke-Bo4Setup -Game (Get-CatalogGame -Id 'bo4')
        Should -Invoke Read-Host -Times 0
        Should -Invoke Install-GameClient -Times 0
    }
}
Describe "Reading Battle.net's own files" {
    # A current client writes Agent-<timestamp>.log inside Agent.<build>\Logs and leaves only
    # the Switcher log in Agent\Logs. The session token is in the numbered folder's log, so a
    # lookup that stops at Agent\Logs finds nothing - and the Agent answers 401 for a request
    # without the token, which the panel then reported as "not signed in".
    It 'reads the session token from Agent.<build>\Logs when Logs holds only the Switcher' {
        $directory = Join-Path $TestDrive 'agent-nested'
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Logs') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Agent.9886\Logs') -Force
        Set-Content -LiteralPath (Join-Path $directory 'Logs\Switcher-1.log') -Value 'no token here'
        Set-Content -LiteralPath (Join-Path $directory 'Agent.9886\Logs\Agent-1.log') -Value '{ "authorization": "6404383529665933772", }'
        Get-BattleNetAgentTokenFromFiles -AgentDirectory $directory | Should -Be '6404383529665933772'
    }

    It 'takes the newest token, not one an earlier run left' {
        $directory = Join-Path $TestDrive 'agent-two-runs'
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Agent.9886\Logs') -Force
        $older = Join-Path $directory 'Agent.9886\Logs\Agent-old.log'
        $newer = Join-Path $directory 'Agent.9886\Logs\Agent-new.log'
        Set-Content -LiteralPath $older -Value '"authorization": "16877400871293933471",'
        Set-Content -LiteralPath $newer -Value '"authorization": "6404383529665933772",'
        [IO.File]::SetLastWriteTimeUtc($older, [DateTime]::UtcNow.AddHours(-2))
        [IO.File]::SetLastWriteTimeUtc($newer, [DateTime]::UtcNow)
        Get-BattleNetAgentTokenFromFiles -AgentDirectory $directory | Should -Be '6404383529665933772'
        # Both are offered, newest first, so a stale log cannot make a live Agent look
        # signed out: the caller tries the next one instead of stopping at the 401.
        $candidates = @(Get-BattleNetAgentTokenCandidates -AgentDirectory $directory)
        $candidates[0] | Should -Be '6404383529665933772'
        $candidates[1] | Should -Be '16877400871293933471'
    }

    It 'reads the port the Agent logged inside Agent.<build>\Logs' {
        $directory = Join-Path $TestDrive 'agent-port-nested'
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Agent.9886\Logs') -Force
        Set-Content -LiteralPath (Join-Path $directory 'Agent.9886\Logs\Agent-1.log') -Value '[I] listening on 127.0.0.1:58039'
        Get-BattleNetAgentPortFromLog -LogDirectory $directory | Should -Be 58039
    }

    It 'counts a PC with only Battle.net Launcher.exe as having Battle.net' {
        # The 2.x client's updater renames the old Battle.net.exe and redirects the
        # shortcuts, so the uninstall entry points at a folder that holds the launcher only.
        $folder = Join-Path $TestDrive 'BattleNetLauncherOnly'
        $null = New-Item -ItemType Directory -Path $folder -Force
        [IO.File]::WriteAllText((Join-Path $folder 'Battle.net Launcher.exe'), 'placeholder')
        Mock Get-ItemProperty { [pscustomobject]@{ InstallLocation = $folder; DisplayIcon = '' } } `
            -ParameterFilter { $LiteralPath -like '*Uninstall\Battle.net' }
        (Get-BattleNetRegisteredExecutable) | Should -BeExactly (Join-Path $folder 'Battle.net Launcher.exe')
    }

    It 'confirms a signed-in client whose token is only in the numbered Agent log' {
        $agent = Start-TestAgentServer -Token '6404383529665933772'
        $directory = Join-Path $TestDrive 'agent-session-nested'
        try {
            $null = New-Item -ItemType Directory -Path (Join-Path $directory 'Agent.9886\Logs') -Force
            Set-Content -LiteralPath (Join-Path $directory 'Agent.9886\Logs\Agent-1.log') -Value '"authorization": "6404383529665933772",'
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgentDirectory { $directory }
            # The client itself says the account connected (a live Agent alone says nothing).
            $clientLog = Join-Path $TestDrive 'agent-session-nested-client.log'
            Set-Content -LiteralPath $clientLog -Value 'I [BNLogin] {Main} Logged into Battle.net successfully. |bnet=1:0:5ae2f6f1'
            # No token passed in: this is what the panel does - the token has to be found.
            $session = Get-BattleNetSession -AgentBase $agent.Base -LoginLogPath $clientLog
            $session.Running | Should -BeTrue
            $session.SignedIn | Should -BeTrue
        } finally {
            Stop-TestAgentServer $agent
        }
    }

    It 'says the sign-in was not confirmed instead of claiming they are signed out' {
        $game = Get-CatalogGame -Id 'bo4'
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = 'Battle.net has not written its session token yet.' } }
        $step = @(Get-Bo4SetupSteps -Game $game | Where-Object { $_.Id -eq 'session' })[0]
        $step.Detail | Should -Match 'has not confirmed the sign-in'
        $step.Detail | Should -Match 'press Check again'
        @($step.Buttons | ForEach-Object { $_.Label }) -join '|' | Should -Be 'Open Battle.net|Check again'
    }
}

Describe "Reading the sign-in from Battle.net's own log" {
    # The Agent answers with its own token whether or not anyone is signed in, so a live
    # Agent is not a sign-in. These lines are copied from a real Battle.net client log: the
    # account connecting, and the log-in screen coming up.
    It 'reads a signed-in client from the login line the client writes' {
        $log = Join-Path $TestDrive 'client-login-in.log'
        Set-Content -LiteralPath $log -Value @(
            'D 2026-11-30 08:46:10.470106 [UnifiedAuth] {} UAuth: browser state changed: Login',
            'D 2026-11-30 08:46:10.477684 [UnifiedAuth] {Main} UAuth: begin loading: https://account.battle.net/login/en/login.app?app=app',
            'I 2026-11-30 08:46:46.821988 [BNLogin] {Main} Logged into Battle.net successfully. |bnet=1:0:5ae2f6f1|game=2:100417070:357d4934')
        $state = Get-BattleNetClientLoginState -LogPath $log
        $state.Known | Should -BeTrue
        $state.SignedIn | Should -BeTrue
        $state.LogPath | Should -Be $log
    }

    It 'reads the log-in screen again once the client goes back to it' {
        $log = Join-Path $TestDrive 'client-login-out.log'
        Set-Content -LiteralPath $log -Value @(
            'I 2026-11-30 08:46:46.821988 [BNLogin] {Main} Logged into Battle.net successfully. |bnet=1:0:5ae2f6f1',
            'D 2026-11-30 09:12:04.000000 [UnifiedAuth] {} UAuth: browser state changed: Login',
            'D 2026-11-30 09:12:04.010000 [UnifiedAuth] {Main} UAuth: begin loading: https://account.battle.net/login/en/login.app?app=app')
        $state = Get-BattleNetClientLoginState -LogPath $log
        $state.Known | Should -BeTrue
        $state.SignedIn | Should -BeFalse
        $state.Detail | Should -Match 'log-in screen'
    }

    It 'says the client has not written a log instead of guessing' {
        $state = Get-BattleNetClientLoginState -LogDirectory (Join-Path $TestDrive 'no-client-logs')
        $state.Known | Should -BeFalse
        $state.SignedIn | Should -BeFalse
        $state.Detail | Should -Match 'not written its log'
    }

    It 'reads the newest client log of the folder' {
        $directory = Join-Path $TestDrive 'client-logs'
        $null = New-Item -ItemType Directory -Path $directory -Force
        $old = Join-Path $directory 'battle.net-20261130T081000.000000.log'
        Set-Content -LiteralPath $old -Value 'I [BNLogin] {Main} Logged into Battle.net successfully. |bnet=1:0:5ae2f6f1'
        (Get-Item -LiteralPath $old).LastWriteTime = [DateTime]::Now.AddMinutes(-30)
        $new = Join-Path $directory 'battle.net-20261130T090000.000000.log'
        Set-Content -LiteralPath $new -Value 'D [UnifiedAuth] {Main} UAuth: browser state changed: Login'
        @(Get-BattleNetClientLog -Directory $directory | ForEach-Object { $_.FullName }) -join '|' | Should -Be $new
        (Get-BattleNetClientLoginState -LogDirectory $directory).SignedIn | Should -BeFalse
    }
}

Describe 'Refusals the player has to act on' {
    It 'marks a refusal so the window can show it as one message box' {
        $refusal = New-BlockedError -Message 'Uninstall it in Battle.net first.'
        $refusal -is [System.Exception] | Should -BeTrue
        $refusal.Message | Should -Be 'Uninstall it in Battle.net first.'
        (Test-BlockedError -Exception $refusal) | Should -BeTrue
        # A bug is not marked: it still gets the ACTION FAILED block with its stack trace.
        (Test-BlockedError -Exception (New-Object System.InvalidOperationException 'boom')) | Should -BeFalse
        (Test-BlockedError -Exception $null) | Should -BeFalse
    }
}

Describe 'Step 3 turning Done by itself' {
    # Signing in used to need Check again. The panel now asks the Agent every few seconds with
    # the same start-now/read-later pair the download watch uses, and refreshes itself (the
    # panel closes and its own loop shows it again) the moment the sign-in answers.
    BeforeAll {
        Add-Type -AssemblyName WindowsBase

        # Runs the watch the way its timer does (a tick every couple of seconds), in short
        # steps, until it ends or the ticks run out.
        function Wait-SignInWatch {
            param([int]$Ticks = 40)
            for ($tick = 0; $tick -lt $Ticks; $tick++) {
                Update-Bo4SignInWatch
                if ($null -eq $global:Bo4SignInWatch) { break }
                Start-Sleep -Milliseconds 50
            }
        }

        # The steps of a panel whose Battle.net is installed and still signed out.
        function New-SignedOutSteps {
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = 'not yet' } }
            Mock Get-CatalogGameFolder { $null }
            $global:MainWindow = [pscustomobject]@{ IsVisible = $false }
            return @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        }
    }

    AfterEach {
        Stop-Bo4SignInWatch
        $global:MainWindow = $null
        $global:Bo4SetupPanel = $null
        $global:TestSignInRefresh = $null
        $global:TestSignInStarts = $null
        $global:TestSignInSignedIn = $null
    }

    It 'asks the Agent by itself and refreshes the panel when the sign-in shows' {
        $agent = Start-TestAgentServer -Token 'live-token'
        try {
            $steps = New-SignedOutSteps
            $steps[2].State | Should -Be 'To do'
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            Mock Get-BattleNetAgentTokenCandidates { @('live-token') }
            Mock Get-BattleNetClientLoginState { [pscustomobject]@{ Known = $true; SignedIn = $true; LogPath = ''; Detail = 'Battle.net is signed in.' } }
            Mock Update-Bo4SetupPanelAfterWait { $global:TestSignInRefresh = $true }

            $watch = Start-Bo4SignInWatch -Steps $steps
            $watch | Should -Not -BeNullOrEmpty
            $null = Wait-SignInWatch

            # The watch found the session and ended itself; the panel is told to show again.
            $global:Bo4SignInWatch | Should -BeNullOrEmpty
            $global:TestSignInRefresh | Should -BeTrue
            @(Get-AgentRequests $agent 'GET' '/agent').Count | Should -BeGreaterThan 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'keeps asking while the Agent refuses, and refreshes nothing' {
        $agent = Start-TestAgentServer -DenySession
        try {
            $steps = New-SignedOutSteps
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            Mock Get-BattleNetAgentTokenCandidates { @('stale-one', 'stale-two') }
            Mock Get-BattleNetClientLoginState { [pscustomobject]@{ Known = $true; SignedIn = $true; LogPath = ''; Detail = 'Battle.net is signed in.' } }
            Mock Update-Bo4SetupPanelAfterWait { $global:TestSignInRefresh = $true }

            $null = Start-Bo4SignInWatch -Steps $steps
            $null = Wait-SignInWatch -Ticks 8

            $global:Bo4SignInWatch | Should -Not -BeNullOrEmpty
            $global:TestSignInRefresh | Should -BeNullOrEmpty
            # Both tokens were tried before it settled into waiting again.
            @(Get-AgentRequests $agent 'GET' '/agent').Count | Should -BeGreaterThan 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'waits while the Agent answers but Battle.net is still on its log-in screen' {
        # The bug this covers: the Agent answers with its own token before anyone signs in,
        # which used to end the watch and turn step 3 Done under a signed-out player.
        $agent = Start-TestAgentServer
        try {
            $steps = New-SignedOutSteps
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            Mock Get-BattleNetAgentTokenCandidates { @('test-token') }
            $global:TestSignInSignedIn = $false
            Mock Get-BattleNetClientLoginState {
                if ($global:TestSignInSignedIn) { return [pscustomobject]@{ Known = $true; SignedIn = $true; LogPath = ''; Detail = 'Battle.net is signed in.' } }
                return [pscustomobject]@{ Known = $true; SignedIn = $false; LogPath = ''; Detail = 'Battle.net is still on its log-in screen.' }
            }
            Mock Update-Bo4SetupPanelAfterWait { $global:TestSignInRefresh = $true }

            $null = Start-Bo4SignInWatch -Steps $steps
            $null = Wait-SignInWatch -Ticks 8
            $global:Bo4SignInWatch | Should -Not -BeNullOrEmpty
            $global:TestSignInRefresh | Should -BeNullOrEmpty
            @(Get-AgentRequests $agent 'GET' '/agent').Count | Should -BeGreaterThan 0

            # Signing in shows in the client's log, and that is when the row turns Done.
            $global:TestSignInSignedIn = $true
            $null = Wait-SignInWatch
            $global:Bo4SignInWatch | Should -BeNullOrEmpty
            $global:TestSignInRefresh | Should -BeTrue
        } finally { Stop-TestAgentServer $agent }
    }

    It 'does not ask when step 3 is already Done, or when there is no panel' {
        Mock Get-BattleNetAgent { throw 'nothing may ask the Agent when there is nothing to wait for' }
        Mock Get-BattleNetAgentTokenCandidates { throw 'no token lookup either' }
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $true; Base = ''; Error = '' } }
        Mock Get-CatalogGameFolder { $null }
        $global:MainWindow = [pscustomobject]@{ IsVisible = $false }
        $signedIn = @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4'))
        $signedIn[2].State | Should -Be 'Done'
        Start-Bo4SignInWatch -Steps $signedIn | Should -BeNullOrEmpty

        # A console run lists the steps and returns: no window, so no timer to run.
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = '' } }
        $global:MainWindow = $null
        Start-Bo4SignInWatch -Steps @(Get-Bo4SetupSteps -Game (Get-CatalogGame -Id 'bo4')) | Should -BeNullOrEmpty
    }

    It 'runs while the panel is open and stops when it closes' {
        Mock Get-CatalogGameFolder { $null }
        Mock Test-BattleNetInstalled { $true }
        Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $false; Base = ''; Error = '' } }
        Mock Show-Bo4SetupDialog { '' }
        Mock Start-Bo4SignInWatch { $global:TestSignInStarts = @($Steps).Count; $null }
        Mock Stop-Bo4SignInWatch { }
        $global:MainWindow = [pscustomobject]@{ IsVisible = $false }
        Invoke-Bo4Setup -Game (Get-CatalogGame -Id 'bo4')
        # Every step was handed over, step 3 among them, and the watch is stopped when the
        # panel closes.
        $global:TestSignInStarts | Should -Be 6
        Should -Invoke Start-Bo4SignInWatch -Times 1 -Exactly
        Should -Invoke Stop-Bo4SignInWatch -Times 1 -Exactly
    }
}

Describe 'The Project BO4 client waits for the download' {
    BeforeAll {
        # Battle.net lays the game's own exe down in the first minutes of the download, so a
        # folder that passes the game check says nothing about the download being finished.
        $script:bo4DownloadFolder = Join-Path $TestDrive 'bo4-still-downloading'
        $null = New-Item -ItemType Directory -Path $script:bo4DownloadFolder -Force
        [IO.File]::WriteAllText((Join-Path $script:bo4DownloadFolder 'BlackOps4.exe'), 'placeholder')
    }

    It 'refuses while Battle.net is still downloading the game' {
        # Battle.net's own record: 2.9% of the download is on disk, the rest is on its way.
        # The mock runs inside the code under test, where a local $agent would hide this
        # one, so the server is held in a global the mock can always see.
        $global:Bo4TestDownloadAgent = Start-TestAgentServer -Progress @(0.029)
        try {
            Mock Get-BattleNetAgent { New-TestAgent $global:Bo4TestDownloadAgent }
            $refused = $null
            try { $null = Install-GameClient -GameId 'bo4' -ClientId 'shield' -GameFolder $script:bo4DownloadFolder } catch { $refused = $_ }
            $refused | Should -Not -BeNullOrEmpty -Because 'the client must not go on top of a game that is still downloading'
            $refused.Exception.Message | Should -Match 'still downloading'
            $refused.Exception.Message | Should -Match '2\.9%'
            $refused.Exception.Message | Should -Match 'nothing was changed'
            [bool]$refused.Exception.Data['CodhqBlocked'] | Should -BeTrue
            # One message for the player, not a stack trace, and nothing written to the folder.
            @(Get-ChildItem -LiteralPath $script:bo4DownloadFolder -Force).Count | Should -Be 1
        } finally { Stop-TestAgentServer $global:Bo4TestDownloadAgent; $global:Bo4TestDownloadAgent = $null }
    }

    It 'goes ahead once Battle.net has finished the download' {
        # The same folder, and Battle.net's record now says the download is complete.
        $global:Bo4TestDownloadAgent = Start-TestAgentServer -Progress @(1.0)
        try {
            Mock Get-BattleNetAgent { New-TestAgent $global:Bo4TestDownloadAgent }
            Mock Set-BattleNetProductLocale { $true }
            # The install plan is the first thing after the checks: stopping there proves the
            # client was let through, without downloading 2 GB in a test.
            Mock Get-ClientInstallPlan { throw 'install plan reached' }
            { Install-GameClient -GameId 'bo4' -ClientId 'shield' -GameFolder $script:bo4DownloadFolder } | Should -Throw '*install plan reached*'
        } finally { Stop-TestAgentServer $global:Bo4TestDownloadAgent; $global:Bo4TestDownloadAgent = $null }
    }

    It 'does not block when Battle.net cannot be asked about the download' {
        # Battle.net closed or signed out: no download can be running, so the folder that
        # holds the game is all there is to go on and a reinstall is not refused.
        Mock Get-BattleNetAgent { throw 'Battle.net is not running' }
        Mock Set-BattleNetProductLocale { $true }
        Mock Get-ClientInstallPlan { throw 'install plan reached' }
        { Install-GameClient -GameId 'bo4' -ClientId 'shield' -GameFolder $script:bo4DownloadFolder } | Should -Throw '*install plan reached*'
    }
}

Describe "Shield's own download and the client's settings" {
    BeforeAll {
        function Write-TestBytes {
            param([Parameter(Mandatory)][string]$Path, [int]$Count = 0)
            $dir = Split-Path -Parent $Path
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $null = New-Item -ItemType Directory -Path $dir -Force }
            [IO.File]::WriteAllBytes($Path, [byte[]]::new($Count))
        }
    }

    It 'counts what a fresh download has written so far' {
        $folder = Join-Path $TestDrive 'shield-dl-fresh'
        $parts = Join-Path $folder 'project-bo4\temp\launcher_dl'
        Write-TestBytes -Path (Join-Path $parts 'chunk-1.bin') -Count 1024
        Write-TestBytes -Path (Join-Path $parts 'game\chunk-2.bin') -Count 2048
        Get-ShieldDownloadBytes -GameFolder $folder | Should -Be 3072
    }

    It 'counts a resumed download from the parts already on disk' {
        $folder = Join-Path $TestDrive 'shield-dl-resumed'
        $parts = Join-Path $folder 'project-bo4\temp\launcher_dl'
        Write-TestBytes -Path (Join-Path $parts 'done.bin') -Count 1048576
        Get-ShieldDownloadBytes -GameFolder $folder | Should -Be 1048576
        # and nothing at all before the first part lands
        Get-ShieldDownloadBytes -GameFolder (Join-Path $TestDrive 'shield-dl-empty') | Should -Be 0
    }

    It 'writes the download as one line, in the words the Battle.net download uses' {
        $line = Format-ShieldProgress -Phase 'downloading' -Done 1572864 -Total 2358705162 -Rate 1048576 -SecondsLeft 120
        $line | Should -BeLike 'Shield: downloading*'
        $line | Should -Match '0[.,]1%'
        $line | Should -Match '1[.,]50 MB of 2[.,]20 GB'
        $line | Should -Match '1[.,]00 MB/s'
        $line | Should -Match '2 minute\(s\) left'
    }

    It 'shows a known zero as 0 B instead of a gap' {
        # the launcher writes its parts late, so the first seconds are 0 of the total
        $line = Format-ShieldProgress -Phase 'downloading' -Done 0 -Total 259624824
        $line | Should -Match '^Shield: downloading 0% - 0 B of 247[.,]6 MB$'
        $line | Should -Not -Match '  '
    }

    It 'claims no speed or time left it has not measured' {
        $line = Format-ShieldProgress -Phase 'downloading' -Done 1572864 -Total 2358705162
        $line | Should -Match '1[.,]50 MB of 2[.,]20 GB'
        $line | Should -Not -Match '/s'
        $line | Should -Not -Match 'left'
    }

    It 'counts files while the files are put in place' {
        Format-ShieldProgress -Phase 'installing' -Files 61 | Should -Be 'Shield: installing 61 file(s) ...'
        Format-ShieldProgress -Phase 'checking' | Should -Be 'Shield: checking what has to be downloaded ...'
    }

    It 'fills the progress bar by the download share' {
        Get-ShieldProgressPercent -Phase 'downloading' -Done 500 -Total 1000 | Should -Be 50
        Get-ShieldProgressPercent -Phase 'downloading' -Done 2000 -Total 1000 | Should -Be 100
        Get-ShieldProgressPercent -Phase 'checking' -Done 0 -Total 0 | Should -Be 0
        # the download is finished once the files go in place
        Get-ShieldProgressPercent -Phase 'installing' -Done 0 -Total 61 | Should -Be 100
    }

    It 'writes our bot names once, into the file the client reads' {
        $folder = Join-Path $TestDrive 'shield-bots'
        $null = New-Item -ItemType Directory -Path (Join-Path $folder 'project-bo4') -Force
        $first = Set-ShieldBotNames -GameFolder $folder
        $first.Written | Should -BeTrue
        $first.Reason | Should -Be 'written'
        @(Get-Content -LiteralPath (Join-Path $folder 'project-bo4\bots.txt')) | Should -Be @(Get-ShieldBotNames)
        # a second install finds its own list and writes nothing again
        $second = Set-ShieldBotNames -GameFolder $folder
        $second.Written | Should -BeFalse
        $second.Reason | Should -Be 'current'
    }

    It 'brings a list we wrote before up to date' {
        $folder = Join-Path $TestDrive 'shield-bots-old'
        $path = Join-Path $folder 'project-bo4\bots.txt'
        $null = New-Item -ItemType Directory -Path (Join-Path $folder 'project-bo4') -Force
        # the seven names an older install wrote
        [IO.File]::WriteAllText($path, "Lark_Star`r`nMuhi`r`nRafie`r`nSharko`r`nSlomo`r`nxib`r`nmelly`r`n")
        $result = Set-ShieldBotNames -GameFolder $folder
        $result.Written | Should -BeTrue
        $result.Reason | Should -Be 'updated'
        @(Get-Content -LiteralPath $path) | Should -Be @(Get-ShieldBotNames)
        # and so does the eight-name list a recent install wrote
        [IO.File]::WriteAllText($path, "Lark_Star`r`nMuhi`r`nRafie`r`nSharko`r`nSlomo`r`nxib`r`nmelly`r`nArya`r`n")
        (Set-ShieldBotNames -GameFolder $folder).Reason | Should -Be 'updated'
        @(Get-Content -LiteralPath $path).Count | Should -Be @(Get-ShieldBotNames).Count
        # and the fourteen-name list the last build wrote
        [IO.File]::WriteAllText($path, ((@('Lark_Star', 'Muhi', 'Rafie', 'Sharko', 'Slomo', 'xib', 'melly', 'Arya', 'Not', 'NierPea', 'ATE47', 'Wanted', 'Divity', 'RealD4rk9') -join "`r`n") + "`r`n"))
        (Set-ShieldBotNames -GameFolder $folder).Reason | Should -Be 'updated'
        @(Get-Content -LiteralPath $path) | Should -Be @(Get-ShieldBotNames)
    }

    It 'has more names than a packed lobby can hold, with room to spare' {
        # Shield's own options slider moves shield_com_clients to 126 clients, so 125 bots sit
        # beside the host; the custom-game screen asks for 12, a locked zombies lobby for 4
        $ceiling = Get-ShieldBotCeiling
        $ceiling | Should -Be 125
        $pool = @(Get-ShieldBotNames)
        $pool.Count | Should -BeGreaterThan $ceiling
        $pool.Count | Should -BeGreaterOrEqual ([int][math]::Ceiling($ceiling * 1.25))
    }

    It 'spells every bot name differently, whatever the case' {
        $pool = @(Get-ShieldBotNames)
        @($pool | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique).Count | Should -Be $pool.Count
        # our names and the ones the client shipped with are all still there
        foreach ($name in @('Lark_Star', 'Muhi', 'Rafie', 'Sharko', 'Slomo', 'xib', 'melly', 'Arya', 'Not', 'NierPea', 'ATE47', 'Wanted', 'Divity', 'RealD4rk9')) {
            $pool | Should -Contain $name
        }
    }

    It 'gives every bot in a packed lobby a name of its own' {
        # the client walks the file in order and starts over at the end (its log hands Lark_Star
        # to the ninth bot out of an eight-name file); this is that order over a full lobby
        $pool = @(Get-ShieldBotNames)
        $assigned = for ($i = 0; $i -lt (Get-ShieldBotCeiling); $i++) { $pool[$i % $pool.Count] }
        @($assigned | Sort-Object -Unique).Count | Should -Be (Get-ShieldBotCeiling)
        # the fourteen-name list this replaces wrapped after fourteen
        $old = @($pool | Select-Object -First 14)
        $oldAssigned = for ($i = 0; $i -lt (Get-ShieldBotCeiling); $i++) { $old[$i % $old.Count] }
        @($oldAssigned | Sort-Object -Unique).Count | Should -Be 14
    }

    It 'writes no repeated name into bots.txt' {
        $folder = Join-Path $TestDrive 'shield-bots-unique'
        $null = New-Item -ItemType Directory -Path (Join-Path $folder 'project-bo4') -Force
        $null = Set-ShieldBotNames -GameFolder $folder
        $lines = @(Get-Content -LiteralPath (Join-Path $folder 'project-bo4\bots.txt'))
        $lines.Count | Should -Be @(Get-ShieldBotNames).Count
        @($lines | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique).Count | Should -Be $lines.Count
    }

    It 'keeps a bot list the player edited' {
        $folder = Join-Path $TestDrive 'shield-bots-owned'
        $path = Join-Path $folder 'project-bo4\bots.txt'
        Write-TestBytes -Path (Join-Path $folder 'project-bo4\keep.bin') -Count 1
        [IO.File]::WriteAllText($path, "MyBot`r`nAnotherBot`r`n")
        $result = Set-ShieldBotNames -GameFolder $folder
        $result.Written | Should -BeFalse
        $result.Reason | Should -Be 'kept'
        Get-Content -LiteralPath $path -Raw | Should -Be "MyBot`r`nAnotherBot`r`n"
    }

    It 'turns random bot skins on only when the setting is missing' {
        $folder = Join-Path $TestDrive 'shield-random-bots'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $path = Join-Path $folder 'project-bo4.json'
        [IO.File]::WriteAllText($path, '{"identity":{"name":"Lark_Star"}}')
        Set-ShieldRandomBots -GameFolder $folder | Should -BeTrue
        $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        [int]$data.lua.botsrandom | Should -Be 1
        $data.identity.name | Should -Be 'Lark_Star'
        # and it never flips a choice the player made
        [IO.File]::WriteAllText($path, '{"lua":{"botsrandom":0}}')
        Set-ShieldRandomBots -GameFolder $folder | Should -BeFalse
        [int](Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).lua.botsrandom | Should -Be 0
    }

    It 'puts a random bots value the client reads as off back to 1' {
        $folder = Join-Path $TestDrive 'shield-random-bots-bad-value'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $path = Join-Path $folder 'project-bo4.json'
        # the client only reads 1 as on: project-bo4.json holding 10 logs "set shield_botsrandom 0"
        [IO.File]::WriteAllText($path, '{"lua":{"botsrandom":10}}')
        Set-ShieldRandomBots -GameFolder $folder | Should -BeTrue
        [int](Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).lua.botsrandom | Should -Be 1
        # and a value already on is left alone
        Set-ShieldRandomBots -GameFolder $folder | Should -BeFalse
    }

    It 'does not create project-bo4.json just to set a default' {
        $folder = Join-Path $TestDrive 'shield-random-bots-absent'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Set-ShieldRandomBots -GameFolder $folder | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $folder 'project-bo4.json') | Should -BeFalse
    }

    It 'installs the pinned bot-look script build with a backup and a working restore' {
        $folder = Join-Path $TestDrive 'shield-support-upgrade'
        $mod = Join-Path $folder 'project-bo4\internals\T8ShieldSupport'
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'Scripts') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'SupportUtils') -Force
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportGSC.gsic'), 'old gsc')
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportCSC.csic'), 'old csc')
        [IO.File]::WriteAllText((Join-Path $mod 'SupportUtils\SupportHashes.txt'), "0x96EF2A02, setrandomskin`r`n")
        $src = Join-Path $TestDrive 'shield-support-pinned'
        $null = New-Item -ItemType Directory -Path $src -Force
        [IO.File]::WriteAllText((Join-Path $src 'compiled.gsic'), 'new gsc')
        [IO.File]::WriteAllText((Join-Path $src 'compiled.csic'), 'new csc')
        [IO.File]::WriteAllText((Join-Path $src 'hashes.txt'), "0x7E50F1FD, botpicklook`r`n0xFFED3C14, bottakelook`r`n0x6D7735DE, assign_remaining_players`r`n")
        $files = foreach ($item in @(
            @('compiled.gsic', 'Scripts\SupportGSC.gsic'),
            @('compiled.csic', 'Scripts\SupportCSC.csic'),
            @('hashes.txt', 'SupportUtils\SupportHashes.txt'))) {
            $path = Join-Path $src $item[0]
            [pscustomobject]@{ Name = $item[0]; Target = $item[1]; Sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant(); Size = (Get-Item -LiteralPath $path).Length; Url = '' }
        }
        $pin = [pscustomobject]@{ Commit = 'f6c271aad15e5706a34a015d39c01371dad732fb'; Files = @($files) }

        $result = Install-ShieldSupportBotLook -GameFolder $folder -Pin $pin -SourceFolder $src
        $result.State | Should -Be 'installed'
        Get-Content -LiteralPath (Join-Path $mod 'Scripts\SupportGSC.gsic') -Raw | Should -Match 'new gsc'
        Get-ShieldSupportBotLook -GameFolder $folder | Should -Be 'lobby'
        # every replaced file is kept, and the restore copies the three back in one command
        Test-Path -LiteralPath $result.Restore | Should -BeTrue
        foreach ($name in @('Scripts\SupportGSC.gsic', 'Scripts\SupportCSC.csic', 'SupportUtils\SupportHashes.txt')) {
            Test-Path -LiteralPath (Join-Path $result.Backup $name) | Should -BeTrue
        }
        Get-Content -LiteralPath (Join-Path $result.Backup 'Scripts\SupportGSC.gsic') -Raw | Should -Match 'old gsc'
        $restoreText = Get-Content -LiteralPath $result.Restore -Raw
        $restoreText | Should -Match 'Split-Path -Parent \$MyInvocation\.MyCommand\.Path'
        $restoreText | Should -Match 'SupportGSC\.gsic'
        $restoreText | Should -Match 'SupportCSC\.csic'
        $restoreText | Should -Match 'SupportHashes\.txt'
    }

    It 'changes nothing when the pinned build does not match its checksum' {
        $folder = Join-Path $TestDrive 'shield-support-bad-hash'
        $mod = Join-Path $folder 'project-bo4\internals\T8ShieldSupport'
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'Scripts') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'SupportUtils') -Force
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportGSC.gsic'), 'old gsc')
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportCSC.csic'), 'old csc')
        [IO.File]::WriteAllText((Join-Path $mod 'SupportUtils\SupportHashes.txt'), "0x96EF2A02, setrandomskin`r`n")
        $src = Join-Path $TestDrive 'shield-support-tampered'
        $null = New-Item -ItemType Directory -Path $src -Force
        [IO.File]::WriteAllText((Join-Path $src 'compiled.gsic'), 'tampered gsc')
        [IO.File]::WriteAllText((Join-Path $src 'compiled.csic'), 'new csc')
        [IO.File]::WriteAllText((Join-Path $src 'hashes.txt'), "0xFFED3C14, bottakelook`r`n")
        $files = foreach ($item in @(
            @('compiled.gsic', 'Scripts\SupportGSC.gsic'),
            @('compiled.csic', 'Scripts\SupportCSC.csic'),
            @('hashes.txt', 'SupportUtils\SupportHashes.txt'))) {
            $path = Join-Path $src $item[0]
            [pscustomobject]@{ Name = $item[0]; Target = $item[1]; Sha256 = '0' * 64; Size = (Get-Item -LiteralPath $path).Length; Url = '' }
        }
        $pin = [pscustomobject]@{ Commit = 'f6c271aad15e5706a34a015d39c01371dad732fb'; Files = @($files) }
        $result = Install-ShieldSupportBotLook -GameFolder $folder -Pin $pin -SourceFolder $src
        $result.State | Should -Be 'failed'
        Get-Content -LiteralPath (Join-Path $mod 'Scripts\SupportGSC.gsic') -Raw | Should -Match 'old gsc'
        Get-ShieldSupportBotLook -GameFolder $folder | Should -Be 'spawn'
    }

    It 'leaves a build that already has the bot-look code alone' {
        $folder = Join-Path $TestDrive 'shield-support-current'
        $mod = Join-Path $folder 'project-bo4\internals\T8ShieldSupport'
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'Scripts') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'SupportUtils') -Force
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportGSC.gsic'), 'current gsc')
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportCSC.csic'), 'current csc')
        [IO.File]::WriteAllText((Join-Path $mod 'SupportUtils\SupportHashes.txt'), "0xFFED3C14, bottakelook`r`n")
        $result = Install-ShieldSupportBotLook -GameFolder $folder
        $result.State | Should -Be 'present'
        $result.Backup | Should -Be ''
        Get-Content -LiteralPath (Join-Path $mod 'Scripts\SupportGSC.gsic') -Raw | Should -Match 'current gsc'
        Test-Path -LiteralPath (Join-Path $mod 'SupportUtils\codhq-backup') | Should -BeFalse
    }

    It 'keeps the launcher''s content check in step with the pinned build' {
        # the launcher compares every file inside T8ShieldSupport.zip with the sizes and CRC-32s in
        # its content manifest, so a replaced script would turn Play into DOWNLOAD FILES; the install
        # leaves a copy of that manifest with only those three entries rewritten
        $folder = Join-Path $TestDrive 'shield-support-pin'
        $mod = Join-Path $folder 'project-bo4\internals\T8ShieldSupport'
        $launcher = Join-Path $folder 'project-bo4\launcher'
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'Scripts') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $mod 'SupportUtils') -Force
        $null = New-Item -ItemType Directory -Path $launcher -Force
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportGSC.gsic'), 'old gsc')
        [IO.File]::WriteAllText((Join-Path $mod 'Scripts\SupportCSC.csic'), 'old csc')
        [IO.File]::WriteAllText((Join-Path $mod 'SupportUtils\SupportHashes.txt'), "0x96EF2A02, setrandomskin`r`n")
        $src = Join-Path $TestDrive 'shield-support-pinned'
        $null = New-Item -ItemType Directory -Path $src -Force
        [IO.File]::WriteAllText((Join-Path $src 'compiled.gsic'), 'new gsc')
        [IO.File]::WriteAllText((Join-Path $src 'compiled.csic'), 'new csc')
        [IO.File]::WriteAllText((Join-Path $src 'hashes.txt'), "0xFFED3C14, bottakelook`r`n0x7E50F1FD, botpicklook`r`n0x6D7735DE, assign_remaining_players`r`n")
        $files = foreach ($item in @(
            @('compiled.gsic', 'Scripts\SupportGSC.gsic'),
            @('compiled.csic', 'Scripts\SupportCSC.csic'),
            @('hashes.txt', 'SupportUtils\SupportHashes.txt'))) {
            $path = Join-Path $src $item[0]
            [pscustomobject]@{ Name = $item[0]; Target = $item[1]; Sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant(); Size = (Get-Item -LiteralPath $path).Length; Url = '' }
        }
        $pin = [pscustomobject]@{ Commit = 'f6c271aad15e5706a34a015d39c01371dad732fb'; Files = @($files) }
        # the published manifest's shape, with the release build's numbers in it
        $manifest = [pscustomobject]@{
            version = '2026.11.25-0503'
            files   = @([pscustomobject]@{
                path = 'project-bo4/launcher/packages/T8ShieldSupport.zip'
                component = 'support'; size = 1; sha256 = ('b' * 64); parts = @()
                extract = 'project-bo4/internals/T8ShieldSupport'
                entries = @(
                    [pscustomobject]@{ path = 'Scripts/SupportGSC.gsic'; size = 9; crc32 = 9 }
                    [pscustomobject]@{ path = 'Scripts/SupportCSC.csic'; size = 9; crc32 = 9 }
                    [pscustomobject]@{ path = 'SupportUtils/SupportHashes.txt'; size = 9; crc32 = 9 })
            })
        }
        $remote = Join-Path $launcher 'manifest-remote.json'
        [IO.File]::WriteAllText($remote, ($manifest | ConvertTo-Json -Depth 20))
        Set-Content -LiteralPath (Join-Path $launcher 'content-url.txt') -Value $remote -Encoding ASCII

        $result = Install-ShieldSupportBotLook -GameFolder $folder -Pin $pin -SourceFolder $src
        $result.State | Should -Be 'installed'
        $result.Pin | Should -Be (Join-Path $launcher 'content-pinned')
        (Get-Content -LiteralPath (Join-Path $launcher 'content-url.txt') -Raw).Trim() | Should -Be (Join-Path $launcher 'content-pinned')
        (Get-Content -LiteralPath (Join-Path $launcher 'content-pinned\source-url.txt') -Raw).Trim() | Should -Be $remote
        $kept = Get-Content -LiteralPath (Join-Path $launcher 'content-pinned\manifest.json') -Raw | ConvertFrom-Json
        $kept.version | Should -Be '2026.11.25-0503'
        $entries = @(@($kept.files)[0].entries)
        @($entries).Count | Should -Be 3
        foreach ($name in @('Scripts/SupportGSC.gsic', 'Scripts/SupportCSC.csic', 'SupportUtils/SupportHashes.txt')) {
            $entry = @($entries | Where-Object { $_.path -eq $name }) | Select-Object -First 1
            $local = Join-Path $mod ($name -replace '/', '\')
            ([int64]$entry.size) | Should -Be ([int64](Get-Item -LiteralPath $local).Length)
            ([int64]$entry.crc32) | Should -Be ([int64](Get-ShieldContentCrc32 -Path $local))
        }
        # a second run on the same folder keeps the copy in step with the installed files, instead of
        # putting the release's three sizes back (which is what offers the old build again)
        $again = Install-ShieldSupportBotLook -GameFolder $folder -Pin $pin -SourceFolder $src
        $again.State | Should -Be 'present'
        $keptAgain = Get-Content -LiteralPath (Join-Path $launcher 'content-pinned\manifest.json') -Raw | ConvertFrom-Json
        $entriesAgain = @(@($keptAgain.files)[0].entries)
        foreach ($name in @('Scripts/SupportGSC.gsic', 'Scripts/SupportCSC.csic', 'SupportUtils/SupportHashes.txt')) {
            $entry = @($entriesAgain | Where-Object { $_.path -eq $name }) | Select-Object -First 1
            $local = Join-Path $mod ($name -replace '/', '\')
            ([int64]$entry.size) | Should -Be ([int64](Get-Item -LiteralPath $local).Length)
            ([int64]$entry.crc32) | Should -Be ([int64](Get-ShieldContentCrc32 -Path $local))
        }
        # and the one-line restore drops the copy and points the check back at the published one
        $restoreText = Get-Content -LiteralPath $result.Restore -Raw
        $restoreText | Should -Match 'content-pinned'
        $restoreText | Should -Match 'source-url\.txt'
    }

    It 'reads whether the installed Support mod build gives bots lobby outfits' {
        $folder = Join-Path $TestDrive 'shield-bot-look-build'
        $utils = Join-Path $folder 'project-bo4\internals\T8ShieldSupport\SupportUtils'
        # no Support mod at all: nothing is claimed
        Get-ShieldSupportBotLook -GameFolder $folder | Should -Be 'unknown'
        Get-ShieldSupportBotLookNote -State 'unknown' | Should -Be ''
        $null = New-Item -ItemType Directory -Path $utils -Force
        $path = Join-Path $utils 'SupportHashes.txt'
        # the build Shield's content release serves (2026.11.25-0503): random outfit at spawn only
        [IO.File]::WriteAllText($path, "0x96EF2A02, setrandomskin`r`n0x1FD45A22, enablebotsprint`r`n")
        Get-ShieldSupportBotLook -GameFolder $folder | Should -Be 'spawn'
        (Get-ShieldSupportBotLookNote -State 'spawn') | Should -Match 'pre-game lobby'
        # the mod's 26 November fix carries the draft detour: the look is taken in the draft, after the map loads
        [IO.File]::WriteAllText($path, "0xFFED3C14, bottakelook`r`n0x6D7735DE, assign_remaining_players`r`n")
        Get-ShieldSupportBotLook -GameFolder $folder | Should -Be 'lobby'
        (Get-ShieldSupportBotLookNote -State 'lobby') | Should -Match 'draft'
        (Get-ShieldSupportBotLookNote -State 'lobby') | Should -Match 'pre-game lobby still draws one character'
    }

    It 'offers one Play for Black Ops 4, with the client server written' {
        $bo4 = Get-CatalogGame -Id 'bo4'
        @($bo4.Modes).Count | Should -Be 1
        @($bo4.Modes)[0].Id | Should -Be 'play'
        @($bo4.Modes)[0].Label | Should -Be 'Play'
        @($bo4.Modes)[0].Config.Values['demonware.ipv4'] | Should -Be '78.157.42.107'
    }
}
