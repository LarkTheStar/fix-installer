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
            [switch]$HandOver
        )
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $state = [hashtable]::Synchronized(@{
            Requests = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
            Step = 0
        })
        $shell = [powershell]::Create()
        $serverScript = @'
param($listener, $token, $denySession, $queueError, $progress, $handOver, $state)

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
        [void]$shell.AddScript($serverScript).AddArgument($listener).AddArgument($Token).AddArgument([bool]$DenySession).AddArgument($QueueError).AddArgument([double[]]$Progress).AddArgument([bool]$HandOver).AddArgument($state)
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
    It 'sends the install, the folder and the language, then follows the download' {
        $folder = Join-Path $TestDrive 'bo4-happy'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -Progress @(0.35, 1.0)
        try {
            Mock Start-Sleep { }
            Mock Write-Progress { }
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
            $result.Complete | Should -BeTrue
            $result.Ok | Should -BeTrue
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
            # The progress the Agent reports reached our own progress bar.
            Should -Invoke Write-Progress -ParameterFilter { $PercentComplete -eq 35 }
            # enUS went into Battle.net's launch options too.
            Should -Invoke Set-BattleNetProductLocale -ParameterFilter { $Product -eq 'VIPR' -and $Locale -eq 'enUS' }
        } finally { Stop-TestAgentServer $agent }
    }

    It 'treats Battle.net taking the install over as success' {
        $folder = Join-Path $TestDrive 'bo4-handover'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $agent = Start-TestAgentServer -HandOver
        try {
            Mock Start-Sleep { }
            Mock Write-Progress { }
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            $result = Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder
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
            Mock Start-Sleep { }
            Mock Write-Progress { }
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-BattleNetAgent { New-TestAgent $agent }
            { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*refused*'
            @(Get-AgentRequests $agent 'POST' '/install/viper').Count | Should -Be 0
        } finally { Stop-TestAgentServer $agent }
    }

    It 'refuses a folder that already holds something' {
        $folder = Join-Path $TestDrive 'bo4-occupied'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Set-Content -LiteralPath (Join-Path $folder 'notes.txt') -Value 'mine'
        Mock Get-BattleNetAgent { throw 'the Agent must not be asked about an occupied folder' }
        { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*empty folder*'
    }

    It 'points at the Battle.net download page when Battle.net is not installed' {
        $folder = Join-Path $TestDrive 'bo4-nobnet'
        $null = New-Item -ItemType Directory -Path $folder -Force
        Mock Test-BattleNetInstalled { $false }
        Mock Get-BattleNetAgent { throw 'the Agent must not be looked for when Battle.net is missing' }
        { Invoke-BattleNetInstall -Game (Get-CatalogGame -Id 'bo4') -GameFolder $folder } | Should -Throw '*download.battle.net*'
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
        $game.BattleNet.GetUrl | Should -Match 'download\.battle\.net'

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
    It 'Check again turns the session row green against a live Agent' {
        $agent = Start-TestAgentServer
        try {
            Mock Test-BattleNetInstalled { $true }
            $session = Get-BattleNetSession -AgentBase $agent.Base -Token 'test-token'
            $session.SignedIn | Should -BeTrue
            $session.Running | Should -BeTrue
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
            Mock Start-Sleep { }
            Mock Write-Progress { }
            Mock Set-BattleNetProductLocale { $true }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-CatalogGameFolder { $folder }
            Mock Get-BattleNetSession { [pscustomobject]@{ Installed = $true; Executable = ''; Running = $true; SignedIn = $true; Base = ''; Error = '' } }
            $game = Get-CatalogGame -Id 'bo4'
            @(Get-Bo4SetupSteps -Game $game)[4].State | Should -Be 'To do'

            $result = Invoke-BattleNetInstall -Game $game -GameFolder $folder -AgentBase $agent.Base -Token 'test-token'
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
            Mock Start-Sleep { }
            Mock Write-Progress { }
            Mock Test-BattleNetInstalled { $true }
            Mock Get-CatalogGameFolder { $folder }
            Mock Set-BattleNetProductLocale { $true }
            $result = Invoke-BattleNetInstall -Game $game -GameFolder $folder -AgentBase $agent.Base -Token 'test-token'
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
