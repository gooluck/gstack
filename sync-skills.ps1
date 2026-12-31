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
    Write-Host '[1/5] 已跳过上游 git pull。' -ForegroundColor Yellow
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
                Write-Host '[1/5] 正在拉取上游更新 (git pull upstream main --ff-only)...' -ForegroundColor Cyan
                git -C $repoRoot pull upstream main --ff-only
            } else {
                Write-Host '[1/5] 正在拉取上游更新 (git pull --ff-only)...' -ForegroundColor Cyan
                git -C $repoRoot pull --ff-only
            }
            $pullExit = $LASTEXITCODE
        } else {
            if ($hasOrigin -and $currentBranch -and $currentBranch -ne 'HEAD') {
                Write-Host "[1/5] 正在同步个人分支配置 (git pull --ff-only origin $currentBranch)..." -ForegroundColor Cyan
                git -C $repoRoot pull --ff-only origin $currentBranch
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "提示：拉取 origin/$currentBranch 未成功（可能尚未推送或网络不可用），继续使用本地配置。" -ForegroundColor Yellow
                }
            }
            if ($hasUpstream) {
                Write-Host '[1/5] 正在获取并合并上游更新 (upstream/main)...' -ForegroundColor Cyan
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
Write-Host '[2/5] 正在读取 selected-skills.txt...' -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $configFile -PathType Leaf)) {
    Write-Host "错误：找不到配置文件 $configFile" -ForegroundColor Red
    exit 1
}

$rawLines = [System.IO.File]::ReadAllLines($configFile, [System.Text.Encoding]::UTF8)
$validEntries = New-Object System.Collections.Generic.List[hashtable]
$validSkillNames = New-Object System.Collections.Generic.List[string]
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$skippedCount = 0

foreach ($line in $rawLines) {
    $cleaned = ($line -replace '#.*$', '').Trim()
    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        continue
    }
    $parts = $cleaned -split '\s+'
    $skillName = $parts[0]
    $enableAuto = $false
    if ($parts.Count -ge 2) {
        if ($parts.Count -eq 2 -and $parts[1].Equals('auto', [System.StringComparison]::OrdinalIgnoreCase)) {
            $enableAuto = $true
        } else {
            Write-Host "  [警告] 未识别的标记，将按默认手动触发处理: $cleaned" -ForegroundColor Yellow
        }
    }
    if (-not $seen.Add($skillName)) {
        continue
    }
    if ($skillName -notmatch $namePattern) {
        Write-Host "  [跳过] 技能名称格式无效: $skillName" -ForegroundColor Yellow
        $skippedCount++
        continue
    }
    $skillMd = Join-Path (Join-Path $skillsSourceDir $skillName) 'SKILL.md'
    if (-not (Test-Path -LiteralPath $skillMd -PathType Leaf)) {
        Write-Host "  [跳过] 未找到技能或缺少 SKILL.md: $skillName" -ForegroundColor Yellow
        $skippedCount++
        continue
    }
    $validEntries.Add(@{ Name = $skillName; Auto = $enableAuto })
    $validSkillNames.Add($skillName)
}

Write-Host "有效技能数: $($validSkillNames.Count)（跳过: $skippedCount）"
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
    if (-not ($validSkillNames -contains $oldName)) {
        $toRemove.Add($oldName)
    }
}

# 4. 同步到 Antigravity 与 Codex
Write-Host '[3/5] 正在同步技能到目标目录...' -ForegroundColor Cyan
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$removedDirCount = 0
foreach ($t in $targets) {
    Write-Host "-> 目标: $($t.Name) ($($t.Path))"
    if (-not (Test-Path -LiteralPath $t.Path -PathType Container)) {
        New-Item -ItemType Directory -Path $t.Path -Force | Out-Null
    }

    foreach ($entry in $validEntries) {
        $name = $entry.Name
        $src = Join-Path $skillsSourceDir $name
        $dst = Join-Path $t.Path $name
        if (Test-Path -LiteralPath $dst) {
            Remove-Item -LiteralPath $dst -Recurse -Force
        }
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force

        if ($entry.Auto) {
            $dstSkillMd = Join-Path $dst 'SKILL.md'
            if (Test-Path -LiteralPath $dstSkillMd -PathType Leaf) {
                $mdText = [System.IO.File]::ReadAllText($dstSkillMd, [System.Text.Encoding]::UTF8)
                $mdUpdated = [regex]::Replace($mdText, '(?m)^disable-model-invocation:\s*true(\r?)$', 'disable-model-invocation: false$1')
                [System.IO.File]::WriteAllText($dstSkillMd, $mdUpdated, $utf8NoBom)
            }

            $dstOpenAiYaml = Join-Path (Join-Path $dst 'agents') 'openai.yaml'
            if (Test-Path -LiteralPath $dstOpenAiYaml -PathType Leaf) {
                $yamlText = [System.IO.File]::ReadAllText($dstOpenAiYaml, [System.Text.Encoding]::UTF8)
                $yamlUpdated = [regex]::Replace($yamlText, '(?m)^(\s*)allow_implicit_invocation:\s*false(\r?)$', '${1}allow_implicit_invocation: true$2')
                [System.IO.File]::WriteAllText($dstOpenAiYaml, $yamlUpdated, $utf8NoBom)
            }

            Write-Host "  [同步] $name -> $($t.Name) [已开启自动触发]" -ForegroundColor Cyan
        } else {
            Write-Host "  [同步] $name -> $($t.Name)" -ForegroundColor Green
        }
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
Write-Host '[4/5] 正在记录已同步状态...' -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $stateDir -PathType Container)) {
    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
}
[System.IO.File]::WriteAllLines($stateFile, $validSkillNames.ToArray(), $utf8NoBom)
Write-Host ''

# 6. 自动生成中文调用一图流 HTML（本地生成物，自动写入 .git/info/exclude）
Write-Host '[5/5] 正在生成中文调用一图流 HTML...' -ForegroundColor Cyan
$cheatsheetPath = Join-Path $repoRoot 'skill-cheatsheet.html'
$gitExcludePath = Join-Path $repoRoot '.git\info\exclude'
if (Test-Path -LiteralPath $gitExcludePath -PathType Leaf) {
    $excludeLines = [System.IO.File]::ReadAllLines($gitExcludePath, [System.Text.Encoding]::UTF8)
    $alreadyExcluded = $false
    foreach ($el in $excludeLines) {
        if ($el.Trim() -eq '/skill-cheatsheet.html') {
            $alreadyExcluded = $true
            break
        }
    }
    if (-not $alreadyExcluded) {
        $excludeText = [System.IO.File]::ReadAllText($gitExcludePath, [System.Text.Encoding]::UTF8)
        if ($excludeText.Length -gt 0 -and -not $excludeText.EndsWith("`n")) {
            $excludeText += "`r`n"
        }
        $excludeText += "/skill-cheatsheet.html`r`n"
        [System.IO.File]::WriteAllText($gitExcludePath, $excludeText, $utf8NoBom)
    }
}

$categoryOrder = @(
    '1. 动手前：理清想法 & 搞懂代码',
    '2. 设计与编码：定结构 & 守规范',
    '3. 修 Bug、压测与自检',
    '4. 写文档与沟通表达',
    '5. 其他技能'
)

$skillCatalog = @{
    'how' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '摸清代码流程'
        When     = '只读不改，看清模块运行流程、层级与归属'
        Agy      = '用 how 帮我看看这个模块是怎么跑的'
        Codex    = '$how 这个模块是怎么跑的，新代码该放哪层'
    }
    'why' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '查历史设计原因'
        When     = '翻 Git 提交与 PR 记录，查清当年为什么这样设计'
        Agy      = '用 why 查一下这里为什么要这样设计'
        Codex    = '$why 查下这块逻辑的提交历史和设计原因'
    }
    'teach' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '讲透复杂模块'
        When     = '组合 how + why + 图示，由浅入深讲明白一个模块'
        Agy      = '用 teach 把这套机制从头到尾给我讲明白'
        Codex    = '$teach 给我讲透这个子系统的原理和改动'
    }
    'sharpen' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '深化需求提示词'
        When     = '把模糊想法打磨得更深入，列出遗漏点并重写需求'
        Agy      = '用 sharpen 先帮我把这个需求打磨清楚：我想做一个 xxx'
        Codex    = '$sharpen 我想做一个 xxx，先帮我锐化需求'
    }
    'reframe' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '专业术语重构'
        When     = '把大白话转成专业术语与跨领域解法，附参考链接'
        Agy      = '用 reframe 看看我做的这个东西业内专业怎么叫'
        Codex    = '$reframe 我在做的这个功能业内专业叫什么'
    }
    'in-your-own-words' = @{
        Category = '1. 动手前：理清想法 & 搞懂代码'
        Title    = '目标复述对齐'
        When     = '让 AI 用自己的话复述你的目标，确认没理解偏'
        Agy      = '用 in-your-own-words 复述一下你理解的需求'
        Codex    = '$in-your-own-words 复述一下我这次的目标'
    }
    'architect' = @{
        Category = '2. 设计与编码：定结构 & 守规范'
        Title    = '先定架构方案'
        When     = '动手前对比两套结构/数据结构方案，定好边界'
        Agy      = '用 architect 先出两套结构方案对比，先别写代码'
        Codex    = '$architect 给这个需求先定好数据结构和模块边界'
    }
    'principle-boundary-discipline' = @{
        Category = '2. 设计与编码：定结构 & 守规范'
        Title    = '入口边界校验'
        When     = '校验集中在接口/配置/CLI 入口，内部逻辑保持纯函数'
        Agy      = '按 principle-boundary-discipline 整理一下，把校验收到入口'
        Codex    = '$principle-boundary-discipline 把校验收到入口，核心改成纯函数'
    }
    'principle-type-system-discipline' = @{
        Category = '2. 设计与编码：定结构 & 守规范'
        Title    = '静态类型纪律'
        When     = '用类型把非法状态挡在编译期，避免同类型参数混用'
        Agy      = '按 principle-type-system-discipline 重新设计这几个类型'
        Codex    = '$principle-type-system-discipline 优化结构定义，避免非法状态'
    }
    'typescript-best-practices' = @{
        Category = '2. 设计与编码：定结构 & 守规范'
        Title    = 'TypeScript 规范'
        When     = '16 条严格 TS 纪律（禁 as/any、判别联合、穷尽检查）'
        Agy      = '按 typescript-best-practices 重构这段 TS 代码'
        Codex    = '$typescript-best-practices 按规范检查并优化这些 ts 文件'
    }
    'tdd' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '测试驱动修 Bug'
        When     = '先写能复现问题的失败测试，再做最小改动通过'
        Agy      = '用 tdd 修这个报错，先写个失败测试再改'
        Codex    = '$tdd 修复 xxx 报错，先复现再做最小修复'
    }
    'blast-radius' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '爆炸半径排查'
        When     = '上线前查连锁破坏风险，并跑真实脚本证明安全'
        Agy      = '用 blast-radius 查查这次改动会不会把别处改崩'
        Codex    = '$blast-radius 检查当前改动的影响面并跑脚本验证'
    }
    'correct' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '根治重复犯错'
        When     = '按架构→类型→Lint→测试把反复踩的坑固化进代码'
        Agy      = '用 correct 把刚才这个坑用代码或检查规则堵死'
        Codex    = '$correct 总结反复犯的错并用类型或测试兜住'
    }
    'benchmark-checklist' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '性能压测打假'
        When     = '7 项核查清单（瓶颈/调优/错误率/复现性）防假提速'
        Agy      = '用 benchmark-checklist 审查一下这次性能测试结果'
        Codex    = '$benchmark-checklist 核查这份压测数据有没有水分'
    }
    'interrogate' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '红队对抗挑刺'
        When     = '多角度尝试破坏改动，只保留跑出失败证据的问题'
        Agy      = '用 interrogate 对当前改动做一次对抗审查'
        Codex    = '$interrogate 尽量找出这次改动的真实边界漏洞'
    }
    'arena' = @{
        Category = '3. 修 Bug、压测与自检'
        Title    = '多方案竞争评审'
        When     = '多角度独立出方案并交叉评审、融合最优部分'
        Agy      = '用 arena 对比几个方案并综合最优设计'
        Codex    = '$arena 针对这个大设计做多方案对比评审'
    }
    'technical-writing' = @{
        Category = '4. 写文档与沟通表达'
        Title    = '技术文档写作'
        When     = '按教程/指南/参考/原理标准写 README、方案与 PR 说明'
        Agy      = '用 technical-writing 帮我写一份清晰的 README'
        Codex    = '$technical-writing 按规范写一份使用指南或 PR 说明'
    }
    'unslop' = @{
        Category = '4. 写文档与沟通表达'
        Title    = '去 AI 味润色'
        When     = '删掉套话、废话开场和 AI 腔，让文字更直接干练'
        Agy      = '用 unslop 把上面这段重写一遍，去掉 AI 味'
        Codex    = '$unslop 精简这段说明，删掉套话'
    }
    'bro' = @{
        Category = '4. 写文档与沟通表达'
        Title    = '说人话重述'
        When     = '抛掉专业黑话，像朋友聊天一样重讲上一条回复'
        Agy      = 'bro 再说一遍'
        Codex    = '$bro 说人话，再解释一遍刚才的方案'
    }
    'ketchup' = @{
        Category = '4. 写文档与沟通表达'
        Title    = '进度速览'
        When     = '用大白话快速汇总本轮进展和等你拍板的事项'
        Agy      = '用 ketchup 汇总一下刚才改了什么、还要我定什么'
        Codex    = '$ketchup 简明汇总进展和待确认事项'
    }
}

$grouped = @{}
foreach ($cat in $categoryOrder) {
    $grouped[$cat] = New-Object System.Collections.Generic.List[hashtable]
}

$autoCount = 0
$manualCount = 0

foreach ($entry in $validEntries) {
    $name = $entry.Name
    if ($entry.Auto) { $autoCount++ } else { $manualCount++ }

    if ($skillCatalog.ContainsKey($name)) {
        $meta = $skillCatalog[$name]
        $item = @{
            Name     = $name
            Auto     = [bool]$entry.Auto
            Category = $meta.Category
            Title    = $meta.Title
            When     = $meta.When
            Agy      = $meta.Agy
            Codex    = $meta.Codex
        }
    } else {
        $fallbackDesc = ''
        $srcMd = Join-Path (Join-Path $skillsSourceDir $name) 'SKILL.md'
        if (Test-Path -LiteralPath $srcMd -PathType Leaf) {
            $mdRaw = [System.IO.File]::ReadAllText($srcMd, [System.Text.Encoding]::UTF8)
            if ($mdRaw -match '(?m)^description:\s*(.+)$') {
                $fallbackDesc = $Matches[1].Trim().Trim('"').Trim("'")
                if ($fallbackDesc.Length -gt 90) {
                    $fallbackDesc = $fallbackDesc.Substring(0, 87) + '...'
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($fallbackDesc)) {
            $fallbackDesc = '详见 skills/' + $name + '/SKILL.md'
        }
        $item = @{
            Name     = $name
            Auto     = [bool]$entry.Auto
            Category = '5. 其他技能'
            Title    = $name
            When     = $fallbackDesc
            Agy      = "用 $name 处理当前任务"
            Codex    = ('$' + $name + ' 处理当前任务')
        }
    }
    $grouped[$item.Category].Add($item)
}

function Escape-Html([string]$text) {
    return [System.Net.WebUtility]::HtmlEncode($text)
}

$nowStamp = (Get-Date).ToString('yyyy-MM-dd HH:mm')
$sectionsSb = New-Object System.Text.StringBuilder

foreach ($cat in $categoryOrder) {
    $items = $grouped[$cat]
    if ($items.Count -eq 0) { continue }
    [void]$sectionsSb.AppendLine('    <section class="category">')
    [void]$sectionsSb.AppendLine('      <h2 class="category-title">' + (Escape-Html $cat) + ' <span class="cat-count">' + $items.Count + '</span></h2>')
    [void]$sectionsSb.AppendLine('      <div class="grid">')
    foreach ($it in $items) {
        $hName  = Escape-Html $it.Name
        $hTitle = Escape-Html $it.Title
        $hWhen  = Escape-Html $it.When
        $hAgy   = Escape-Html $it.Agy
        $hCodex = Escape-Html $it.Codex
        if ($it.Auto) {
            $badgeHtml = '<span class="badge badge-auto">⚡ 默认自动触发</span>'
            $cardClass = 'card card-auto'
        } else {
            $badgeHtml = '<span class="badge badge-manual">👆 手动点名</span>'
            $cardClass = 'card'
        }
        [void]$sectionsSb.AppendLine('        <article class="' + $cardClass + '">')
        [void]$sectionsSb.AppendLine('          <div class="card-head">')
        [void]$sectionsSb.AppendLine('            <div class="title-wrap">')
        [void]$sectionsSb.AppendLine('              <code class="skill-id">' + $hName + '</code>')
        [void]$sectionsSb.AppendLine('              <span class="skill-title">' + $hTitle + '</span>')
        [void]$sectionsSb.AppendLine('            </div>')
        [void]$sectionsSb.AppendLine('            ' + $badgeHtml)
        [void]$sectionsSb.AppendLine('          </div>')
        [void]$sectionsSb.AppendLine('          <p class="when">' + $hWhen + '</p>')
        [void]$sectionsSb.AppendLine('          <div class="cmd-list">')
        [void]$sectionsSb.AppendLine('            <button type="button" class="cmd-row" data-copy="' + $hAgy + '" title="点击复制 Antigravity 调用词">')
        [void]$sectionsSb.AppendLine('              <span class="pill pill-agy">Antigravity</span>')
        [void]$sectionsSb.AppendLine('              <span class="cmd-text">' + $hAgy + '</span>')
        [void]$sectionsSb.AppendLine('              <span class="copy-hint">复制</span>')
        [void]$sectionsSb.AppendLine('            </button>')
        [void]$sectionsSb.AppendLine('            <button type="button" class="cmd-row" data-copy="' + $hCodex + '" title="点击复制 Codex 调用词">')
        [void]$sectionsSb.AppendLine('              <span class="pill pill-codex">Codex</span>')
        [void]$sectionsSb.AppendLine('              <span class="cmd-text">' + $hCodex + '</span>')
        [void]$sectionsSb.AppendLine('              <span class="copy-hint">复制</span>')
        [void]$sectionsSb.AppendLine('            </button>')
        [void]$sectionsSb.AppendLine('          </div>')
        [void]$sectionsSb.AppendLine('        </article>')
    }
    [void]$sectionsSb.AppendLine('      </div>')
    [void]$sectionsSb.AppendLine('    </section>')
}

$htmlContent = @'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>pstack 中文调用一图流</title>
<style>
  :root {
    --bg: #f4f6fb;
    --card: #ffffff;
    --text: #1f2937;
    --muted: #64748b;
    --border: #e2e8f0;
    --agy-bg: #eef2ff;
    --agy-fg: #3730a3;
    --codex-bg: #ecfdf5;
    --codex-fg: #065f46;
    --auto-bg: #fef3c7;
    --auto-fg: #92400e;
    --auto-border: #fcd34d;
    --manual-bg: #f1f5f9;
    --manual-fg: #475569;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    padding: 24px 18px 40px;
    background: var(--bg);
    color: var(--text);
    font-family: "Microsoft YaHei", "PingFang SC", "Segoe UI", system-ui, sans-serif;
    line-height: 1.5;
  }
  .container { max-width: 1200px; margin: 0 auto; }
  .hero {
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 14px;
    padding: 20px 24px;
    margin-bottom: 20px;
    box-shadow: 0 2px 10px rgba(15, 23, 42, 0.04);
  }
  .hero-top {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: center;
    gap: 12px;
  }
  h1 { margin: 0; font-size: 24px; letter-spacing: 0.2px; }
  .stats { display: flex; flex-wrap: wrap; gap: 8px; }
  .stat {
    font-size: 13px;
    padding: 4px 10px;
    border-radius: 999px;
    background: #f1f5f9;
    color: #334155;
    border: 1px solid var(--border);
  }
  .stat-auto { background: var(--auto-bg); color: var(--auto-fg); border-color: var(--auto-border); }
  .formula-bar {
    margin-top: 14px;
    padding: 10px 14px;
    border-radius: 10px;
    background: #f8fafc;
    border: 1px dashed #cbd5e1;
    display: flex;
    flex-wrap: wrap;
    gap: 16px;
    font-size: 14px;
    color: #334155;
  }
  .formula-bar code {
    font-family: Consolas, "Cascadia Code", monospace;
    background: #e2e8f0;
    padding: 1px 6px;
    border-radius: 4px;
    font-size: 13px;
  }
  .category { margin-bottom: 22px; }
  .category-title {
    margin: 0 0 10px;
    font-size: 17px;
    color: #0f172a;
    display: flex;
    align-items: center;
    gap: 8px;
  }
  .cat-count {
    font-size: 12px;
    font-weight: 600;
    color: var(--muted);
    background: #e2e8f0;
    padding: 1px 8px;
    border-radius: 999px;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(460px, 1fr));
    gap: 12px;
  }
  .card {
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 12px;
    padding: 14px 16px;
    box-shadow: 0 1px 4px rgba(15, 23, 42, 0.03);
  }
  .card-auto { border-left: 4px solid #f59e0b; }
  .card-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    gap: 10px;
    margin-bottom: 6px;
  }
  .title-wrap { display: flex; flex-wrap: wrap; align-items: baseline; gap: 8px; }
  .skill-id {
    font-family: Consolas, "Cascadia Code", monospace;
    font-size: 13px;
    font-weight: 700;
    background: #0f172a;
    color: #f8fafc;
    padding: 2px 7px;
    border-radius: 6px;
  }
  .skill-title { font-size: 15px; font-weight: 700; color: #111827; }
  .badge {
    font-size: 12px;
    font-weight: 600;
    padding: 2px 8px;
    border-radius: 999px;
    white-space: nowrap;
  }
  .badge-auto { background: var(--auto-bg); color: var(--auto-fg); border: 1px solid var(--auto-border); }
  .badge-manual { background: var(--manual-bg); color: var(--manual-fg); border: 1px solid var(--border); }
  .when { margin: 0 0 10px; font-size: 13px; color: var(--muted); }
  .cmd-list { display: flex; flex-direction: column; gap: 6px; }
  .cmd-row {
    width: 100%;
    text-align: left;
    border: 1px solid var(--border);
    background: #f8fafc;
    border-radius: 8px;
    padding: 7px 10px;
    display: flex;
    align-items: center;
    gap: 8px;
    cursor: pointer;
    font: inherit;
    font-size: 13px;
    color: var(--text);
    transition: background 0.12s, border-color 0.12s;
  }
  .cmd-row:hover { background: #eff6ff; border-color: #93c5fd; }
  .cmd-row:active { background: #dbeafe; }
  .pill {
    font-size: 11px;
    font-weight: 700;
    padding: 2px 7px;
    border-radius: 6px;
    white-space: nowrap;
    flex-shrink: 0;
  }
  .pill-agy { background: var(--agy-bg); color: var(--agy-fg); }
  .pill-codex { background: var(--codex-bg); color: var(--codex-fg); }
  .cmd-text { flex: 1; min-width: 0; word-break: break-word; }
  .copy-hint {
    font-size: 11px;
    color: #94a3b8;
    white-space: nowrap;
    flex-shrink: 0;
  }
  .cmd-row:hover .copy-hint { color: #2563eb; }
  .footer {
    text-align: center;
    font-size: 12px;
    color: var(--muted);
    margin-top: 12px;
  }
  .toast {
    position: fixed;
    bottom: 24px;
    left: 50%;
    transform: translateX(-50%) translateY(12px);
    background: #0f172a;
    color: #fff;
    padding: 8px 16px;
    border-radius: 999px;
    font-size: 13px;
    opacity: 0;
    pointer-events: none;
    transition: opacity 0.18s, transform 0.18s;
  }
  .toast.show { opacity: 1; transform: translateX(-50%) translateY(0); }
  @media (max-width: 560px) {
    .grid { grid-template-columns: 1fr; }
  }
  @media print {
    body { background: #fff; padding: 8px; }
    .hero, .card { box-shadow: none; break-inside: avoid; }
    .grid { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; }
    .copy-hint, .toast { display: none; }
  }
</style>
</head>
<body>
  <main class="container">
    <header class="hero">
      <div class="hero-top">
        <h1>pstack 中文调用一图流</h1>
        <div class="stats">
          <span class="stat">已同步 __TOTAL__ 个技能</span>
          <span class="stat stat-auto">⚡ 自动触发 __AUTO__ 个</span>
          <span class="stat">👆 手动点名 __MANUAL__ 个</span>
          <span class="stat">更新于 __STAMP__</span>
        </div>
      </div>
      <div class="formula-bar">
        <span><strong>Antigravity</strong>：<code>用 &lt;技能名&gt; + 你的需求</code></span>
        <span><strong>Codex</strong>：<code>$&lt;技能名&gt; + 你的需求</code></span>
        <span>点击任意调用词卡片即可复制</span>
      </div>
    </header>
__SECTIONS__
    <footer class="footer">
      由 sync-skills.bat 自动生成 · 增删技能请编辑 selected-skills.txt 后双击 sync-skills.bat 刷新本页
    </footer>
  </main>
  <div id="toast" class="toast" role="status" aria-live="polite">已复制！</div>
  <script>
    (function () {
      var toast = document.getElementById('toast');
      var timer = null;
      function showToast(text) {
        toast.textContent = text;
        toast.classList.add('show');
        clearTimeout(timer);
        timer = setTimeout(function () { toast.classList.remove('show'); }, 1400);
      }
      function fallbackCopy(text) {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        try { document.execCommand('copy'); } catch (e) {}
        document.body.removeChild(ta);
      }
      document.querySelectorAll('.cmd-row').forEach(function (btn) {
        btn.addEventListener('click', function () {
          var text = btn.getAttribute('data-copy') || '';
          if (navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(text).then(function () {
              showToast('已复制：' + text);
            }).catch(function () {
              fallbackCopy(text);
              showToast('已复制：' + text);
            });
          } else {
            fallbackCopy(text);
            showToast('已复制：' + text);
          }
        });
      });
    })();
  </script>
</body>
</html>
'@

$htmlContent = $htmlContent.Replace('__TOTAL__', [string]$validSkillNames.Count)
$htmlContent = $htmlContent.Replace('__AUTO__', [string]$autoCount)
$htmlContent = $htmlContent.Replace('__MANUAL__', [string]$manualCount)
$htmlContent = $htmlContent.Replace('__STAMP__', $nowStamp)
$htmlContent = $htmlContent.Replace('__SECTIONS__', $sectionsSb.ToString().TrimEnd())

[System.IO.File]::WriteAllText($cheatsheetPath, $htmlContent, $utf8NoBom)

Write-Host ''
Write-Host '========================================' -ForegroundColor Cyan
Write-Host '同步完成！' -ForegroundColor Green
Write-Host "  已同步技能: $($validSkillNames.Count) 个（每个目标目录）"
Write-Host "  已移除技能: $($toRemove.Count) 个（共清理 $removedDirCount 个目录）"
Write-Host "  跳过无效项: $skippedCount 个"
Write-Host "  一图流已生成: $cheatsheetPath" -ForegroundColor Cyan
Write-Host ''
Write-Host '提示：如果新增了技能但在 Antigravity 中未立即出现，请新开对话或重启 Antigravity。' -ForegroundColor Gray
Write-Host '========================================' -ForegroundColor Cyan
exit 0
