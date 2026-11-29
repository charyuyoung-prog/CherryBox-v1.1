#!/usr/bin/env python3
"""阻止已知高代价读取通过body→计算属性/方法重新进入绘制。不是性能测试的替代。"""
import re
import sys
import os
from pathlib import Path

EXPENSIVE = re.compile(r'PickQuickPlayback\.(?:candidates|queue|play)\s*\(|WorkPickerRow\.prepare\s*\(|WorkAudioManagementStore\.(?:add|saveDraft)\s*\(|WorkFolderAssociation\.(?:input|read|check|checkOwnership|apply)\s*\(|WorkFiles\.scanURL\s*\(|LibraryInventoryScan\.(?:read|update)\s*\(|InventoryFileReview\.(?:prepare|accept)\s*\(|ScanFolderSelectionStore\.(?:select|refresh)\s*\(|ScanFolderStore\.shared\.(?:prepare|select|choose|requireLocation)\s*\(|LibraryFolderScan\.(?:scan|sourceURL)\s*\(|PickStoryFoundation\.(?:visibleIDs|deletionPlan)\s*\(|PickProfileArchiveWrite\.prepare\s*\(|DetachedPickArchiveStore\.(?:prepare|sourceEntry)\s*\(|WorkRoleImageArchiveStore\.prepare\s*\(|PickPhotoArchiveStore\.prepare\s*\(|WorkZIPArchiveStore\.archive\s*\(|WorkCoverArchiveStore\.(?:prepare|prepareImport)\s*\(|ArchiveAssets\.(?:capture|bootstrap|storeWorkImage|storePortrait|paths|cover|contains|image)\s*\(|PickProfileStore\.entries\s*\(|(?:peopleCache|totalsCache)\.(?:entries|favoriteWorkIDs|totals)\s*\(|WorkPresentation\.(?:load|overview|liveOverview|allFiles)\s*\(|WorkMetadataArchive\.read\s*\(|JSONDecoder\(\)\.decode\s*\(|FileManager\.default\.(?:enumerator|contentsOfDirectory|attributesOfItem|fileExists)\s*\(|(?:Data|String)\s*\(\s*contentsOf:|ArtworkThumbnailRequest\s*\(\s*url:')
# 已知显示回归：后台请求已规范化URL，不能与原始加载输入URL混比。
MIXED_ARTWORK_IDENTITY = re.compile(r'\b(?:loadedRequest\?|loadedRequest|request)\.url\s*==\s*input\.url')
# 完整摘要含DateFormatter及金额解析，显示社团名不能在绘制中构造它。
METADATA_PARSE = re.compile(r'\bLibraryWorkInfo\s*\(')
EVENTS = re.compile(r'(?:\.(?:task|fileImporter|onAppear|onDisappear|onChange|onReceive|onTapGesture|onEnded|prepareObserved)\b|\bButton\b|\bGreetingWorkImages\b)')
DECL = re.compile(r'(?m)^\s*(?:(?:private|fileprivate|public|internal|static|nonisolated|mutating|override|final)\s+)*(var|func)\s+(\w+)[^\n{]*(?:\n\s+[^\n{]*)?\{')

def mask(text):
    # 保留行号；字符串与注释不作为代码。插值中的重活另由运行计数检查覆盖。
    pattern = r'//[^\n]*|/\*[\s\S]*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\])*"'
    return re.sub(pattern, lambda m: re.sub(r'[^\n]', ' ', m.group()), text)

def closing(code, start):
    depth=0
    for i in range(start,len(code)):
        if code[i]=='{':depth+=1
        elif code[i]=='}':
            depth-=1
            if depth==0:return i
    return len(code)-1

def without_events(code):
    result=list(code)
    for match in EVENTS.finditer(code):
        i=match.end()
        while i<len(code) and code[i].isspace():i+=1
        if i<len(code) and code[i]=='(':
            depth=1;i+=1
            while i<len(code) and depth:
                if code[i]=='(':depth+=1
                elif code[i]==')':depth-=1
                i+=1
            while i<len(code) and code[i].isspace():i+=1
        if i<len(code) and code[i]=='{':
            end=closing(code,i)
            for j in range(i,end+1):
                if result[j]!='\n':result[j]=' '
    return ''.join(result)

def inspect(text):
    code=mask(text);members=[]
    for m in DECL.finditer(code):
        start=m.end()-1;end=closing(code,start)
        # 存储属性初始化不是计算属性。
        if m.group(1)=='var' and '=' in code[m.start():start]:continue
        members.append((m.group(2),m.group(1),start,without_events(code[start+1:end])))
    errors=[]
    def visit(member, chain):
        name,kind,start,body=member
        if name in chain:return
        direct=EXPENSIVE.search(body) or MIXED_ARTWORK_IDENTITY.search(body) or METADATA_PARSE.search(body)
        if direct:
            line=code.count('\n',0,start)+body.count('\n',0,direct.start())+1
            errors.append((line,' → '.join(chain+[name]),direct.group().strip()))
        for child in members:
            if child[0]==name:continue
            token=r'\b'+re.escape(child[0])+(r'\s*\(' if child[1]=='func' else r'\b')
            if re.search(token,body):visit(child,chain+[name])
    for member in members:
        if member[0]=='body':visit(member,[])
    return sorted(set(errors))

def inspect_navigation(text, shared_root=False):
    code=mask(text);errors=[]
    if not shared_root:
        for match in re.finditer(r'\bNavigationStack\b',code):
            errors.append((code.count('\n',0,match.start())+1,'navigation','Use LibraryNavigationStack so the shared routes are registered'))
    for match in re.finditer(r'\bNavigationLink\s*\{',code):
        start=match.end()-1;end=closing(code,start)
        if re.search(r'\b(?:WorkDetailView|WorkDetailDestination|PickDetailView|LibraryView|WorkListDetailView|TrackCollectionDetailView|PickTagCollectionView)\s*\(',code[start:end]):
            errors.append((code.count('\n',0,start)+1,'navigation','Core browsing links must submit LibraryRoute values'))
    route=re.search(r'\benum\s+LibraryRoute\s*[^\{]*\{',code)
    if route:
        start=route.end()-1;end=closing(code,start)
        if re.search(r'\b(?:Work|Track|PickEntry|PickProfile|PreparedPickCatalog|WorkOverview|Data)\b',code[start:end]):
            errors.append((code.count('\n',0,start)+1,'navigation','LibraryRoute must carry lightweight identities, not model graphs or source snapshots'))
    return errors

def self_test():
    assert inspect('struct V {\nvar body: some View { files }\nvar files: String { WorkAudioManagementStore.add(items, to: work, context: context) }\n}')

    assert not inspect('struct V {\nvar body: some View { Text("x").fileImporter(isPresented: flag) { result in Task { read() } } }\nfunc read() { WorkFolderAssociation.input(work, context: context) }\n}')

    assert inspect('struct V {\nvar body: some View { files }\nvar files: String { WorkFolderAssociation.read(source: source, input: input) }\n}')

    assert inspect('struct V {\nvar body: some View { scan }\nvar scan: String { LibraryInventoryScan.update(work, mode: mode, context: context) }\n}')
    assert inspect('struct V {\nvar body: some View { scan }\nvar scan: String { WorkFiles.scanURL(for: path) }\n}')

    assert inspect('struct V {\nvar body: some View { folder }\nvar folder: String { ScanFolderStore.shared.choose(url) }\n}')

    assert inspect('struct V {\nvar body: some View { folder }\nvar folder: String { ScanFolderSelectionStore.refresh(roots, context: context) }\n}')

    assert inspect('struct V {\nvar body: some View { folder }\nvar folder: String { ScanFolderStore.shared.prepare() }\n}')
    assert inspect('struct V {\nvar body: some View { folder }\nvar folder: String { ScanFolderStore.shared.requireLocation(selection) }\n}')
    assert inspect('struct V {\nvar body: some View { folder }\nvar folder: String { LibraryFolderScan.scan(linkedPaths: []) }\n}')

    assert inspect('struct V {\nvar body: some View { cover }\nvar cover: String { WorkCoverArchiveStore.prepare(owner: id, directory: path, archive: data) }\n}')
    assert inspect('struct V {\nvar body: some View { cover }\nvar cover: String { WorkCoverArchiveStore.prepareImport(owner: id, directory: path, archive: data) }\n}')
    assert inspect('struct V {\nvar body: some View { cover }\nvar cover: String { WorkZIPArchiveStore.archive(presentation, for: work, expectedArchive: data) }\n}')
    assert inspect('struct V {\nvar body: some View { photo }\nvar photo: String { PickPhotoArchiveStore.prepare(photo, directory: path) }\n}')
    assert inspect('struct V {\nvar body: some View { photo }\nvar photo: String { WorkRoleImageArchiveStore.prepare(owner: id, directory: path, archive: data) }\n}')
    assert inspect('struct V {\nvar body: some View { person }\nvar person: String { DetachedPickArchiveStore.prepare(entry: entry) }\n}')
    assert inspect('struct V {\nvar body: some View { person }\nvar person: String { DetachedPickArchiveStore.sourceEntry(id: id, sources: sources) }\n}')
    assert inspect('struct V {\nvar body: some View { person }\nvar person: String { PickProfileArchiveWrite.prepare(id: id) }\n}')
    assert inspect('struct V {\nvar body: some View { people }\nvar people: String { PickStoryFoundation.visibleIDs(automatic: [], sources: [], profiles: []) }\n}')
    assert inspect('struct V {\nvar body: some View { images }\nvar images: [String] { ArchiveAssets.paths(directory: path) }\n}')
    assert inspect('struct V {\nvar body: some View { ArchiveAssets.storeWorkImage(owner: id, source: url) }\n}')
    assert not inspect('struct V {\nvar body: some View { Button("Save") { save() } }\nfunc save() { ArchiveAssets.storeWorkImage(owner: id, source: url) }\n}')
    assert inspect_navigation('NavigationLink { [id] in WorkDetailDestination(workID: id) } label: { Text("x") }')
    assert inspect_navigation('NavigationStack { Text("x") }')
    assert not inspect_navigation('NavigationStack { Text("x") }',shared_root=True)
    assert not inspect_navigation('NavigationLink(value: LibraryRoute.work(id)) { Text("x") }')
    assert inspect_navigation('enum LibraryRoute: Hashable { case person(PickEntry) }')
    assert not inspect_navigation('enum LibraryRoute: Hashable { case work(UUID) }')
    assert inspect('struct V {\nvar body: some View { names }\nvar names: [String] { LibraryWorkInfo(overview: overview).names(for: .circles) }\n}')
    assert not inspect('struct V {\nvar body: some View { Text(title).task { info = LibraryWorkInfo(overview: overview) }\n}')
    assert inspect('struct V {\nvar body: some View { WorkPickerRow.prepare(inputs) }\n}')
    assert inspect('struct V {\nvar body: some View { PickQuickPlayback.candidates(for: ids, context: context) }\n}')
    assert not inspect('struct V {\nvar body: some View { Card().highPriorityGesture(LongPressGesture().onEnded { _ in begin() }) }\nfunc begin() { PickQuickPlayback.candidates(for: ids, context: context) }\n}')
    assert inspect('struct V {\nvar body: some View { PickQuickPlayback.play(id, resumes: true, player: player, context: context) }\n}')
    assert not inspect('struct V {\nvar body: some View { Button("播放") { begin() } }\nfunc begin() { PickQuickPlayback.play(id, resumes: true, player: player, context: context) }\n}')
    assert not inspect('struct V {\nvar body: some View { Text(title).task { rows = WorkPickerRow.prepare(inputs) } }\n}')
    assert inspect('struct V {\nvar body: some View { loadedRequest?.url == input.url ? thumbnail : nil }\n}')
    assert inspect('struct V {\nvar body: some View { loadedRequest.flatMap { request in request.url == input.url ? thumbnail : nil } }\n}')
    assert not inspect('struct V {\nvar body: some View { loadedInput == input ? thumbnail : nil }\n}')
    assert inspect('struct V {\nvar body: some View { labels }\nvar labels: some View { current }\nvar current: String { WorkMetadataArchive.read(data) }\n}')
    assert not inspect('struct V {\nvar body: some View { Text(value).task { value = WorkMetadataArchive.read(data) } }\n}')
    assert not inspect('struct V {\nvar body: some View { Button("Read") { read() } }\nfunc read() { WorkPresentation.overview(path) }\n}')
    assert inspect('struct V {\nvar body: some View { NavigationLink { WorkPresentation.overview(path) } label: { Text("x") } }\n}')

if __name__=='__main__':
    self_test()
    root=Path(__file__).resolve().parents[1]/'CherryPlay'/'Features'
    count=0;failed=False
    def files_in(directory):
        # 不用会吞掉PermissionError的rglob：构建沙盒漏配输入时必须失败。
        for entry in os.scandir(directory):
            if entry.is_dir(follow_symlinks=False): yield from files_in(Path(entry.path))
            elif entry.name.endswith('.swift'): yield Path(entry.path)
    for file in sorted(files_in(root)):
        count+=1
        source=file.read_text()
        errors=inspect(source)+inspect_navigation(source,shared_root=file.name=='LibraryNavigation.swift')
        for line,chain,call in errors:
            failed=True;print(f'{file.relative_to(root.parent.parent)}:{line}: {chain}: {call}')
    if count == 0: raise RuntimeError('No source files checked; architecture guard cannot pass')
    print(f'Checked {count} feature files; render boundary '+('FAILED' if failed else 'PASS'))
    sys.exit(1 if failed else 0)
