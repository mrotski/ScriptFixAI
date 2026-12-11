$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
$port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
$url = "http://127.0.0.1:$port/"
$mimeTypes = @{
    '.css'  = 'text/css; charset=utf-8'
    '.html' = 'text/html; charset=utf-8'
    '.ico'  = 'image/x-icon'
    '.js'   = 'text/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.txt'  = 'text/plain; charset=utf-8'
}

function Write-Response($stream, [string]$status, [string]$contentType, [byte[]]$body, [string]$method) {
    $headers = "HTTP/1.1 $status`r`nContent-Type: $contentType`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n`r`n"
    $headerBytes = [Text.Encoding]::ASCII.GetBytes($headers)
    $stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($method -ne 'HEAD' -and $body.Length -gt 0) { $stream.Write($body, 0, $body.Length) }
    $stream.Flush()
}

Write-Host "ScriptFix AI is running at $url"
Write-Host 'Keep this window open while using the browser. Press Ctrl+C to stop it.'
Start-Process $url

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $headerBytes = [Collections.Generic.List[byte]]::new()
            while ($headerBytes.Count -lt 32768) {
                $value = $stream.ReadByte()
                if ($value -lt 0) { break }
                [void]$headerBytes.Add([byte]$value)
                $count = $headerBytes.Count
                if ($count -ge 4 -and $headerBytes[$count - 4] -eq 13 -and $headerBytes[$count - 3] -eq 10 -and $headerBytes[$count - 2] -eq 13 -and $headerBytes[$count - 1] -eq 10) { break }
            }
            $requestLine = [Text.Encoding]::ASCII.GetString($headerBytes.ToArray()).Split("`r`n")[0]
            $parts = $requestLine -split ' ', 3
            if ($parts.Count -lt 2) {
                Write-Response $stream '400 Bad Request' 'text/plain; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes('Bad request')) 'GET'
                continue
            }
            $method = $parts[0]
            $requestPath = [Uri]::UnescapeDataString(($parts[1] -split '\?', 2)[0])
            if ($method -notin @('GET', 'HEAD')) {
                Write-Response $stream '405 Method Not Allowed' 'text/plain; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes('Method not allowed')) $method
                continue
            }
            $relativePath = $requestPath.TrimStart('/').Replace('/', '\')
            if (-not $relativePath) { $relativePath = 'index.html' }
            $filePath = [IO.Path]::GetFullPath((Join-Path $root $relativePath))
            if (-not $filePath.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
                Write-Response $stream '403 Forbidden' 'text/plain; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes('Forbidden')) $method
                continue
            }
            if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
                Write-Response $stream '404 Not Found' 'text/plain; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes('Not found')) $method
                continue
            }
            $extension = [IO.Path]::GetExtension($filePath).ToLowerInvariant()
            $contentType = if ($mimeTypes.ContainsKey($extension)) { $mimeTypes[$extension] } else { 'application/octet-stream' }
            Write-Response $stream '200 OK' $contentType ([IO.File]::ReadAllBytes($filePath)) $method
        } catch [IO.IOException] {
            Write-Warning "A browser connection ended before the response completed: $($_.Exception.Message)"
        } catch [Net.Sockets.SocketException] {
            Write-Warning "A browser connection failed: $($_.Exception.Message)"
        } catch {
            Write-Warning "Could not serve a browser request: $($_.Exception.Message)"
        } finally {
            $client.Close()
        }
    }
} finally {
    $listener.Stop()
}
