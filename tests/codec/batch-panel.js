window.SetInterval(function () {
    const folder = fb.ProfilePath + "walkman-sync\\";
    const req = folder + "qa-action", result = folder + "qa-result";
    if (!utils.IsFile(req)) return;
    let status = "OK";
    try {
        const action = utils.ReadTextFile(req,65001).trim();
        utils.RemovePath(req);
        if (action === "tracks") {
            let items = plman.GetPlaylistItems(0);
            items.RemoveById(0);
            if (!fb.RunContextCommandWithMetadb("Walkman Sync/发送至/Encoder QA",items)) throw Error("native context command lookup failed");
        } else if (action === "manual") {
            if (!fb.RunMainMenuCommand("文件/Walkman Sync/Encoder QA/同步所有订阅播放列表") &&
                !fb.RunMainMenuCommand("File/Walkman Sync/Encoder QA/同步所有订阅播放列表")) throw Error("file menu lookup failed");
        } else {
            brw.init_groups(); brw.actionRows = [brw.getRowIdFromIdx(0),brw.getRowIdFromIdx(1)];
            const actions = buildWalkmanMenu(window.CreatePopupMenu(),1);
            if (!actions) throw Error("adapter returned no actions");
            actions[action === "batch" ? 60000 : 60001]();
        }
    } catch (e) { status = String(e); }
    utils.WriteTextFile(result,status);
},180);
