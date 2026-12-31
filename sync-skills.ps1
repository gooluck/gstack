param(
    [switch]$SkipPull
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$configFile = Join-Path $repoRoot 'selected-skills.txt'
$stateDir = Join-Path $env:LOCALAPPDATA 'pstack-sync'
$stateFile = Join-Path $stateDir 'synced-skills.txt'
$upstreamUrl = 'https://github.com/backnotprop/pstack.git'
$skillsSourceDir = Join-Path $repoRoot 'skills'
$namePattern = '^[a-zA-Z0-9][a-zA-Z0-9._-]*$'

$targets = @(
    @{ Name = 'Antigravity'; Path = Join-Path $env:USERPROFILE '.gemini\config\skills' },
    @{ Name = 'Codex';       Path = Join-Path $env:USERPROFILE '.codex\skills' }
)

Write-Host '========================================' -ForegroundColor Cyan
Write-Host '  pstack 精选技能同步工具' -ForegroundColor Cyan
Write-Host '========================================' -ForegroundColor Cyan
Write-Host "仓库目录: $repoRoot"
Write-Host ''

# 1. 拉取上游更新（失败时仅警告，继续使用本地文件同步）
if ($SkipPull) {
    Write-Host '[1/4] 已跳过上游 git pull。' -ForegroundColor Yellow
} else {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $pullExit = 0
    $currentBranch = ''
    $remotes = @()
    try {
        $remotes = @(git -C $repoRoot remote 2>$null)
        $hasUpstream = $remotes -contains 'upstream'
        $hasOrigin = $remotes -contains 'origin'

        # 在新电脑首次运行时，自动绑定上游并锁定禁止推送
        if (-not $hasUpstream) {
            git -C $repoRoot remote add upstream $upstreamUrl
            if ($LASTEXITCODE -eq 0) {
                git -C $repoRoot remote set-url --push upstream no_push
                $hasUpstream = $true
                Write-Host '[初始化] 已自动绑定上游仓库 upstream 并锁定禁止推送。' -ForegroundColor Green
            } else {
                Write-Host '警告：自动绑定 upstream 失败，跳过上游拉取。' -ForegroundColor Yellow
            }
        }

        $branchRaw = git -C $repoRoot rev-parse --abbrev-ref HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $branchRaw) {
            $currentBranch = $branchRaw.Trim()
        }

        if ($currentBranch -eq 'main') {
            if ($hasUpstream) {
                Write-Host '[1/4] 正在拉取上游更新 (git pull upstream main --ff-only)...' -ForegroundColor Cyan
                git -C $repoRoot pull upstream main --ff-only
            } else {
                Write-Host '[1/4] 正在拉取上游更新 (git pull --ff-only)...' -ForegroundColor Cyan
                git -C $repoRoot pull --ff-only
            }
            $pullExit = $LASTEXITCODE
        } else {
            if ($hasOrigin -and $currentBranch -and $currentBranch -ne 'HEAD') {
                Write-Host "[1/4] 正在同步个人分支配置 (git pull --ff-only origin $currentBranch)..." -ForegroundColor Cyan
                git -C $repoRoot pull --ff-only origin $currentBranch
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "提示：拉取 origin/$currentBranch 未成功（可能尚未推送或网络不可用），继续使用本地配置。" -ForegroundColor Yellow
                }
            }
            if ($hasUpstream) {
                Write-Host '[1/4] 正在获取并合并上游更新 (upstream/main)...' -ForegroundColor Cyan
                git -C $repoRoot fetch upstream main
                if ($LASTEXITCODE -eq 0) {
                    git -C $repoRoot merge upstream/main --no-edit
                    $pullExit = $LASTEXITCODE
                } else {
                    $pullExit = $LASTEXITCODE
                }
            }
        }
    } catch {
        $pullExit = 1
    } finally {
        $ErrorActionPreference = $prevEap
    }

    if ($pullExit -eq 0) {
        Write-Host '上游更新拉取完成。' -ForegroundColor Green
        if (($remotes -contains 'origin') -and $currentBranch -and $currentBranch -ne 'HEAD') {
            $prevEap2 = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $aheadRaw = git -C $repoRoot rev-list --count "origin/$currentBranch..HEAD" 2>$null
                if ($LASTEXITCODE -eq 0 -and $aheadRaw) {
                    $aheadCount = [int]$aheadRaw.Trim()
                    if ($aheadCount -gt 0) {
                        Write-Host "提示：本地 $currentBranch 领先你的 GitHub (origin/$currentBranch) $aheadCount 个提交，如需同步给另一台电脑，可手动运行: git push origin $currentBranch" -ForegroundColor Yellow
                    }
                }
            } catch {
                # 忽略检查失败（例如 origin/$currentBranch 尚未拉取）
            } finally {
                $ErrorActionPreference = $prevEap2
            }
        }
    } else {
        Write-Host '拉取上游更新失败，继续使用本地已有文件同步...' -ForegroundColor Yellow
    }
}
Write-Host ''

# 2. 解析 selected-skills.txt
Write-Host '[2/4] 正在读取 selected-skills.txt...' -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $configFile -PathType Leaf)) {
    Write-Host "错误：找不到配置文件 $configFile" -ForegroundColor Red
    exit 1
}

$rawLines = [System.IO.File]::ReadAllLines($configFile, [System.Text.Encoding]::UTF8)
$validSkills = New-Object System.Collections.Generic.List[string]
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$skippedCount = 0

foreach ($line in $rawLines) {
    $cleaned = ($line -replace '#.*$', '').Trim()
    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        continue
    }
    if (-not $seen.Add($cleaned)) {
        continue
    }
    if ($cleaned -notmatch $namePattern) {
        Write-Host "  [跳过] 技能名称格式无效: $cleaned" -ForegroundColor Yellow
        $skippedCount++
        continue
    }
    $skillMd = Join-Path (Join-Path $skillsSourceDir $cleaned) 'SKILL.md'
    if (-not (Test-Path -LiteralPath $skillMd -PathType Leaf)) {
        Write-Host "  [跳过] 未找到技能或缺少 SKILL.md: $cleaned" -ForegroundColor Yellow
        $skippedCount++
        continue
    }
    $validSkills.Add($cleaned)
}

Write-Host "有效技能数: $($validSkills.Count)（跳过: $skippedCount）"
Write-Host ''

# 3. 读取上次由本脚本同步的技能列表，计算需要移除的项
$previousSkills = New-Object System.Collections.Generic.List[string]
if (Test-Path -LiteralPath $stateFile -PathType Leaf) {
    $stateLines = [System.IO.File]::ReadAllLines($stateFile, [System.Text.Encoding]::UTF8)
    foreach ($line in $stateLines) {
        $item = $line.Trim()
        if (-not [string]::IsNullOrWhiteSpace($item) -and ($item -match $namePattern)) {
            if (-not $previousSkills.Contains($item)) {
                $previousSkills.Add($item)
            }
        }
    }
}

$toRemove = New-Object System.Collections.Generic.List[string]
foreach ($oldName in $previousSkills) {
    if (-not ($validSkills -contains $oldName)) {
        $toRemove.Add($oldName)
    }
}

# 4. 同步到 Antigravity 与 Codex
Write-Host '[3/4] 正在同步技能到目标目录...' -ForegroundColor Cyan
$removedDirCount = 0
foreach ($t in $targets) {
    Write-Host "-> 目标: $($t.Name) ($($t.Path))"
    if (-not (Test-Path -LiteralPath $t.Path -PathType Container)) {
        New-Item -ItemType Directory -Path $t.Path -Force | Out-Null
    }

    foreach ($name in $validSkills) {
        $src = Join-Path $skillsSourceDir $name
        $dst = Join-Path $t.Path $name
        if (Test-Path -LiteralPath $dst) {
            Remove-Item -LiteralPath $dst -Recurse -Force
        }
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        Write-Host "  [同步] $name -> $($t.Name)" -ForegroundColor Green
    }

    foreach ($name in $toRemove) {
        $dst = Join-Path $t.Path $name
        if (Test-Path -LiteralPath $dst) {
            Remove-Item -LiteralPath $dst -Recurse -Force
            Write-Host "  [移除] $name -> $($t.Name)" -ForegroundColor Yellow
            $removedDirCount++
        }
    }
}
Write-Host ''

# 5. 更新本地状态文件
Write-Host '[4/4] 正在记录已同步状态...' -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $stateDir -PathType Container)) {
    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines($stateFile, $validSkills.ToArray(), $utf8NoBom)

Write-Host ''
Write-Host '========================================' -ForegroundColor Cyan
Write-Host '同步完成！' -ForegroundColor Green
Write-Host "  已同步技能: $($validSkills.Count) 个（每个目标目录）"
Write-Host "  已移除技能: $($toRemove.Count) 个（共清理 $removedDirCount 个目录）"
Write-Host "  跳过无效项: $skippedCount 个"
Write-Host ''
Write-Host '提示：如果新增了技能但在 Antigravity 中未立即出现，请新开对话或重启 Antigravity。' -ForegroundColor Gray
Write-Host '========================================' -ForegroundColor Cyan
exit 0
