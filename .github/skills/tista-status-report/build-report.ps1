#requires -Version 5.1
<#
Builds the Tista status report .docx from a content JSON file, using template.docx
for styles, numbering, and page setup. Only the document body is regenerated.

Inline text supports [text](url) hyperlinks and **bold**.
#>
param(
    [Parameter(Mandatory)][string]$Content,
    [string]$Template = (Join-Path $PSScriptRoot 'template.docx'),
    [Parameter(Mandatory)][string]$Output
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:links = [System.Collections.Generic.List[string]]::new()

function Esc([string]$s) { [Security.SecurityElement]::Escape($s) }

function Run([string]$text, [bool]$bold = $false) {
    if ($text -eq '') { return '' }
    $rpr = if ($bold) { '<w:rPr><w:b/><w:bCs/></w:rPr>' } else { '' }
    "<w:r>$rpr<w:t xml:space=`"preserve`">$(Esc $text)</w:t></w:r>"
}

function Inline([string]$text, [bool]$bold = $false) {
    $sb = [Text.StringBuilder]::new()
    $pos = 0
    foreach ($m in [regex]::Matches($text, '\[([^\]]+)\]\((https?://[^)\s]+)\)|\*\*([^*]+)\*\*')) {
        [void]$sb.Append((Run $text.Substring($pos, $m.Index - $pos) $bold))
        if ($m.Groups[2].Success) {
            $script:links.Add($m.Groups[2].Value)
            $id = "rIdLink$($script:links.Count)"
            $rpr = '<w:rPr>' + $(if ($bold) { '<w:b/><w:bCs/>' }) + '<w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr>'
            [void]$sb.Append("<w:hyperlink r:id=`"$id`" w:history=`"1`"><w:r>$rpr<w:t xml:space=`"preserve`">$(Esc $m.Groups[1].Value)</w:t></w:r></w:hyperlink>")
        } else {
            [void]$sb.Append((Run $m.Groups[3].Value $true))
        }
        $pos = $m.Index + $m.Length
    }
    [void]$sb.Append((Run $text.Substring($pos) $bold))
    $sb.ToString()
}

function Para([string]$text = '', [string]$style = '', [int]$numId = 0, [int]$ilvl = 0) {
    $ppr = ''
    if ($style) { $ppr += "<w:pStyle w:val=`"$style`"/>" }
    if ($numId) { $ppr += "<w:numPr><w:ilvl w:val=`"$ilvl`"/><w:numId w:val=`"$numId`"/></w:numPr>" }
    if ($ppr) { $ppr = "<w:pPr>$ppr</w:pPr>" }
    "<w:p>$ppr$(Inline $text)</w:p>"
}

function Bullets($items, [int]$level = 0) {
    foreach ($item in $items) {
        if ($item -is [string]) { Para $item 'ListParagraph' 9 $level }
        else {
            Para $item.text 'ListParagraph' 9 $level
            if ($item.sub) { Bullets $item.sub ($level + 1) }
        }
    }
}

function Table($columns, $rows, $widths) {
    $n = $columns.Count
    if (-not $widths -or $widths.Count -ne $n) { $widths = @(1..$n | ForEach-Object { [int](9360 / $n) }) }
    $grid = ($widths | ForEach-Object { "<w:gridCol w:w=`"$_`"/>" }) -join ''
    $sb = [Text.StringBuilder]::new()
    [void]$sb.Append('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="9360" w:type="dxa"/><w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr>')
    [void]$sb.Append("<w:tblGrid>$grid</w:tblGrid>")
    [void]$sb.Append('<w:tr><w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>')
    for ($i = 0; $i -lt $n; $i++) {
        [void]$sb.Append("<w:tc><w:tcPr><w:tcW w:w=`"$($widths[$i])`" w:type=`"dxa`"/><w:shd w:val=`"clear`" w:color=`"auto`" w:fill=`"D9D9D9`"/></w:tcPr><w:p>$(Inline $columns[$i] $true)</w:p></w:tc>")
    }
    [void]$sb.Append('</w:tr>')
    foreach ($row in $rows) {
        [void]$sb.Append('<w:tr><w:trPr><w:cantSplit/></w:trPr>')
        for ($i = 0; $i -lt $n; $i++) {
            [void]$sb.Append("<w:tc><w:tcPr><w:tcW w:w=`"$($widths[$i])`" w:type=`"dxa`"/></w:tcPr><w:p>$(Inline ([string]$row[$i]))</w:p></w:tc>")
        }
        [void]$sb.Append('</w:tr>')
    }
    [void]$sb.Append('</w:tbl>')
    $sb.ToString()
}

$c = Get-Content -LiteralPath $Content -Raw -Encoding UTF8 | ConvertFrom-Json
$titles = @{
    work     = 'Summary of Work Performed'
    progress = 'Progress Against Planned Schedule'
    problems = 'Potential Problems, Impact, and Recommended Solutions'
    next     = 'Planned Activities for Next Reporting Period'
}
if ($c.titles) { foreach ($k in $titles.Keys.Clone()) { if ($c.titles.$k) { $titles[$k] = $c.titles.$k } } }

$body = [Text.StringBuilder]::new()
function Add([string]$xml) { [void]$body.Append($xml) }

Add (Para $c.title 'Heading1')
foreach ($h in $c.header) { Add (Para $h 'Heading2') }
if ($c.notice) { Add (Para $c.notice) }
Add (Para)

Add (Para $titles.work 'Heading3')
if ($c.work.intro) { Add (Para $c.work.intro) }
foreach ($g in $c.work.groups) {
    Add (Para $g.heading 'Heading4')
    Add (Bullets $g.bullets)
}
Add (Para)

Add (Para $titles.progress 'Heading3')
Add (Table $c.progress.columns $c.progress.rows $c.progress.widths)
Add (Para)
foreach ($n in $c.progress.notes) { Add (Para $n) }
Add (Para)

Add (Para $titles.problems 'Heading3')
Add (Table $c.problems.columns $c.problems.rows $c.problems.widths)
Add (Para)
foreach ($n in $c.problems.notes) { Add (Para $n) }
Add (Para)

Add (Para $titles.next 'Heading3')
if ($c.next.intro) { Add (Para $c.next.intro 'Heading4') }
Add (Bullets $c.next.bullets)
Add (Para)
foreach ($n in $c.next.notes) { Add (Para $n) }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("tista-" + [guid]::NewGuid().ToString('N') + '.docx')
Copy-Item -LiteralPath $Template -Destination $tmp

$zip = [IO.Compression.ZipFile]::Open($tmp, 'Update')
try {
    function ReadEntry($name) {
        $r = [IO.StreamReader]::new($zip.GetEntry($name).Open(), [Text.Encoding]::UTF8)
        try { $r.ReadToEnd() } finally { $r.Close() }
    }
    function WriteEntry($name, $text) {
        $zip.GetEntry($name).Delete()
        $w = [IO.StreamWriter]::new($zip.CreateEntry($name).Open(), [Text.UTF8Encoding]::new($false))
        try { $w.Write($text) } finally { $w.Close() }
    }

    $doc = ReadEntry 'word/document.xml'
    $start = $doc.IndexOf('<w:body>') + '<w:body>'.Length
    $sect = [regex]::Match($doc, '<w:sectPr[\s\S]*?</w:sectPr>\s*</w:body>').Value
    if (-not $sect) { throw 'Template sectPr not found.' }
    $newDoc = $doc.Substring(0, $start) + $body.ToString() + $sect + '</w:document>'
    WriteEntry 'word/document.xml' $newDoc

    $rels = ReadEntry 'word/_rels/document.xml.rels'
    $rels = [regex]::Replace($rels, '<Relationship [^>]*Id="rIdLink\d+"[^>]*/>', '')
    $add = for ($i = 0; $i -lt $script:links.Count; $i++) {
        "<Relationship Id=`"rIdLink$($i + 1)`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink`" Target=`"$(Esc $script:links[$i])`" TargetMode=`"External`"/>"
    }
    WriteEntry 'word/_rels/document.xml.rels' ($rels -replace '</Relationships>', (($add -join '') + '</Relationships>'))
} finally {
    $zip.Dispose()
}

Move-Item -LiteralPath $tmp -Destination $Output -Force
Write-Host "Wrote $Output ($($script:links.Count) hyperlinks)"
