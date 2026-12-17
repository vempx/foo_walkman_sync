#include "sync.h"
#include <cmath>
#include <deque>
#include <future>
#include <sstream>
#include <foobar2000/SDK/album_art.h>
#include <foobar2000/SDK/hasher_md5.h>

namespace wm {
Song::Mode transferMode(const Device &device, const file_info &info, unsigned subsong, const S &extension) {
    const char *encoding = info.info_get("encoding");
    if (device.policy == "all" ||
        (device.policy == "lossless" && encoding && !_stricmp(encoding, "lossless")))
        return Song::convert;
    if (subsong || !_stricmp(extension.c_str(), ".cue"))
        return Song::extract;
    return Song::copy;
}
S outputExtension(const Device &device, Song::Mode mode, const S &extension) {
    if (mode == Song::convert)
        return "." + device.output().extension;
    if (mode == Song::extract)
        return ".flac";
    return extension.empty() ? S{} : safeLeaf(extension);
}
namespace {
std::set<S> busy;
S stampSource(const fs::path &path) {
    return std::to_string(fs::file_size(path)) + ":" +
           std::to_string(fs::last_write_time(path).time_since_epoch().count());
}
album_art_data_ptr transferCover(const Song &s, abort_callback &abort) {
    const auto &front = album_art_ids::cover_front;
    if (s.mode == Song::copy) {
        auto path = s.handle->get_path();
        if (!album_art_editor::g_is_supported_path(path))
            return {};
        try {
            auto embedded = album_art_extractor::g_open({}, path, abort);
            if (embedded->have_entry(front, abort))
                return {};
        } catch (const exception_album_art_not_found &) {
        }
    }
    try {
        auto art = album_art_manager_v2::get()->open(pfc::list_single_ref_t<metadb_handle_ptr>(s.handle),
                                                     pfc::list_single_ref_t<GUID>(front), abort);
        return art->query(front, abort);
    } catch (const exception_album_art_not_found &) {
        return {};
    }
}
S coverHash(const album_art_data_ptr &art) {
    return hasher_md5::get()->process_single(art->data(), art->size()).asString().c_str();
}
Song prepare(metadb_handle_ptr h, const Device &device, titleformat_object::ptr pattern,
             abort_callback &abort) {
    Song s;
    s.handle = h;
    auto sub = h->get_subsong_index();
    auto path = filesystem::g_get_native_path(h->get_path());
    s.path = path.c_str();
    if (s.path.empty())
        throw std::runtime_error(tr("localSource"));
    auto src = fs::path(wide(s.path));
    auto ext = utf(src.extension().wstring());
    s.identity = s.path + "|" + std::to_string(sub);
    file_info_impl info;
    if (!h->get_info(info)) {
        input_info_reader::ptr reader;
        input_entry::g_open_for_info_read(reader, {}, h->get_path(), abort);
        reader->get_info(sub, info, abort);
    }
    bool cue = !_stricmp(ext.c_str(), ".cue");
    s.mode = transferMode(device, info, sub, ext);
    s.signature = stampSource(src);
    if (cue) {
        auto sheet = read(src);
        if (sheet.starts_with("\xef\xbb\xbf"))
            sheet.erase(0, 3);
        std::istringstream lines(std::move(sheet));
        S line;
        while (std::getline(lines, line)) {
            auto begin = line.find_first_not_of(" \t");
            if (begin == S::npos || line.size() <= begin + 4 ||
                _strnicmp(line.c_str() + begin, "FILE", 4) ||
                (line[begin + 4] != ' ' && line[begin + 4] != '\t'))
                continue;
            auto first = line.find_first_not_of(" \t", begin + 4);
            if (first == S::npos)
                continue;
            bool quoted = line[first] == '"';
            if (quoted) ++first;
            auto end = quoted ? line.find('"', first) : line.find_first_of(" \t\r", first);
            auto ref = line.substr(first, end - first);
            if (!ref.empty())
                s.signature += "|" + stampSource(src.parent_path() / wide(ref));
        }
    }
    if (s.mode == Song::convert) {
        s.signature += "|" + encoderSignature(device) + ":" + device.chain;
        auto rate = (unsigned)info.info_get_int("samplerate");
        const auto target = targetRate(device, rate);
        if (target != rate) {
            s.signature += "|" + device.resampler;
            // Preserve 0.1 records when the effective rate and resampler still match.
            const auto oldTarget = rate <= 48000 ? rate : rate % 44100 == 0 ? 44100u : 48000u;
            if (target != oldTarget)
                s.signature += ":" + std::to_string(target);
        }
    }
    if (s.mode == Song::extract) {
        s.signature += "|flac";
    }
    // Do not silently reuse 8-bit exports made with the old signed WAV samples.
    if ((s.mode == Song::extract || (s.mode == Song::convert && device.output().bits == 0)) &&
        info.info_get_int("bitspersample") == 8)
        s.signature += "|pcm8u";
    if (auto cover = transferCover(s, abort)) {
        s.coverHash = coverHash(cover);
        s.signature += "|front:" + s.coverHash;
    }
    pfc::string8 formatted;
    titleformat_text_filter_impl_filename_chars filter;
    h->format_title_from_external_info(info, nullptr, formatted, pattern, &filter);
    s.rel = normalizeRelative(formatted.c_str()) + outputExtension(device, s.mode, ext);
    auto title = info.meta_get("title", 0);
    s.title = title ? title : utf(src.stem().wstring());
    for (auto &c : s.title)
        if (c == '\r' || c == '\n')
            c = ' ';
    s.seconds = (int)std::lround(info.get_length());
    return s;
}
struct Temp {
    fs::path dir = fs::temp_directory_path() / wide("fb2k-walkman-" + unique());
    Temp() { fs::create_directory(dir); }
    ~Temp() {
        std::error_code ec;
        fs::remove_all(dir, ec);
    }
};
struct IgnoreCase {
    bool operator()(const S &a, const S &b) const {
        return CompareStringOrdinal(wide(a).c_str(), -1, wide(b).c_str(), -1, TRUE) == CSTR_LESS_THAN;
    }
};
struct Entry {
    Song song;
    bool ok = false;
    std::optional<Stamp> conflict;
};
struct Manifest {
    S id, name;
    size_t total;
    std::vector<Entry *> order;
    struct Output {
        S content = "#EXTM3U\r\n";
        size_t ready = 0;
    };
    Output render() const {
        Output output;
        auto &[content, ready] = output;
        for (const auto *item : order) {
            if (!item->ok) continue;
            const auto &s = item->song;
            content += "#EXTINF:" + std::to_string(s.seconds) + "," + s.title + "\r\n";
            if (s.rel.starts_with('#')) content += ".\\";
            content += s.rel + "\r\n";
            ++ready;
        }
        return output;
    }
};
using Entries = std::map<S, Entry, IgnoreCase>;
bool sameName(const S &a, const S &b) {
    return CompareStringOrdinal(wide(a).c_str(), -1, wide(b).c_str(), -1, TRUE) == CSTR_EQUAL;
}
bool confirmPlaylist(const S &prompt) {
    bool approved = false;
    fb2k::inMainThreadSynchronous2([&] {
        approved = MessageBoxW(core_api::get_main_window(), wide(prompt).c_str(), L"Walkman Sync",
                               MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING) == IDYES;
    });
    return approved;
}
struct ComScope {
    const HRESULT result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~ComScope() { if (SUCCEEDED(result)) CoUninitialize(); }
};
struct EncodedTrack {
    std::unique_ptr<Temp> temp;
    fs::path path;
    S warning;
};
std::future<EncodedTrack> encodeAsync(const Song &song, const Device &device, abort_callback &abort) {
    if (song.mode == Song::copy)
        return {};
    auto job = std::make_shared<std::packaged_task<EncodedTrack()>>([&song, &device, &abort] {
        abort.check();
        ComScope com;
        EncodedTrack result;
        result.temp = std::make_unique<Temp>();
        result.path = result.temp->dir / wide("track" + outputExtension(device, song.mode, {}));
        result.warning = encode(song, device, result.path, abort);
        return result;
    });
    auto result = job->get_future();
    fb2k::inCpuWorkerThread([job = std::move(job)] { (*job)(); });
    return result;
}
struct PendingUpload {
    Entry &entry;
    std::future<EncodedTrack> encoded;
    // The worker borrows the song, device, and abort callback from this sync.
    ~PendingUpload() { if (encoded.valid()) encoded.wait(); }
};
class Transfer : public threaded_process_callback {
  public:
    Device device;
    std::vector<List> lists;
    S report;
    size_t reused = 0, written = 0, playlists = 0;
    const bool automatic;
    const S scope;
    Transfer(Device d, bool autoRun) : device(std::move(d)), automatic(autoRun),
                                      scope(device.id + "\n" + device.root) {}
    void problem(const S &label, const std::exception &e) {
        report += label + " — " + e.what() + "\n";
    }
    void prepareLists(Entries &entries, std::vector<Manifest> &manifests, abort_callback &abort) {
        titleformat_object::ptr pattern;
        if (!titleformat_compiler::get()->compile(pattern, device.pattern.c_str()))
            throw std::runtime_error(tr("invalidPattern"));
        for (auto &list : lists) {
            Manifest *manifest = list.id.empty() ? nullptr :
                &manifests.emplace_back(Manifest{list.id, safeLeaf(list.name) + ".m3u8", list.items.get_count(), {}});
            for (auto h : list.items) {
                abort.check();
                try {
                    auto song = prepare(h, device, pattern, abort);
                    auto rel = song.rel;
                    auto it = entries.find(rel);
                    if (it == entries.end())
                        it = entries.emplace(rel, Entry{std::move(song)}).first;
                    else if (it->second.song.identity != song.identity)
                        throw std::runtime_error(message("trackCollision", {rel}));
                    if (manifest) manifest->order.push_back(&it->second);
                } catch (const exception_aborted &) {
                    throw;
                } catch (const std::exception &e) {
                    problem(h->get_path(), e);
                }
            }
        }
    }
    void record(Db &db, Entry &e, const Stamp &stamp, const char *origin) {
        const auto &s = e.song;
        db.query("INSERT OR REPLACE INTO track VALUES(?,?,?,?,?,?)",
                 {scope, s.rel, s.identity, s.signature, stamp.key(), origin});
        e.ok = true;
    }
    std::set<S> resolveConflicts(Entries &entries, Storage &target, Db &db, abort_callback &abort) {
        std::vector<S> conflicts;
        for (const auto &[rel, e] : entries)
            if (e.conflict) conflicts.push_back(rel);
        if (conflicts.empty()) return {};
        std::set<S> overwrite;
        abort.check();
        if (!automatic)
            fb2k::inMainThreadSynchronous2([&] { overwrite = chooseConflicts(conflicts); });
        for (const auto &rel : conflicts) {
            abort.check();
            if (automatic) {
                report += rel + " — " + tr("syncConflict") + "\n";
                continue;
            }
            if (overwrite.contains(rel)) continue;
            auto &entry = entries.at(rel);
            try {
                auto stamp = target.stat(rel, abort);
                if (!stamp || stamp != entry.conflict)
                    throw std::runtime_error(tr("skipChanged"));
                record(db, entry, *stamp, "adopted");
                ++reused;
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &ex) {
                problem(rel, ex);
            }
        }
        return overwrite;
    }
    void uploadTracks(Entries &entries, Storage &target, Db &db, threaded_process_status &status,
                      abort_callback &abort) {
        auto send = [&](Entry &e, EncodedTrack encoded) {
            auto &s = e.song;
            fs::path src = encoded.temp ? encoded.path : fs::path(wide(s.path));
            if (!encoded.warning.empty())
                report += s.rel + " — " + encoded.warning + "\n";
            if (!s.coverHash.empty()) {
                auto cover = transferCover(s, abort);
                if (!cover || coverHash(cover) != s.coverHash)
                    throw std::runtime_error(tr("coverChanged"));
                if (s.mode == Song::copy) {
                    encoded.temp = std::make_unique<Temp>();
                    auto staged = encoded.temp->dir / (L"track" + src.extension().wstring());
                    fs::copy_file(src, staged);
                    fs::permissions(staged, fs::perms::owner_write, fs::perm_options::add);
                    src = staged;
                }
                pfc::string8 url;
                filesystem::g_get_canonical_path(utf(src.wstring()).c_str(), url);
                if (s.mode == Song::convert && device.output().custom() &&
                    !album_art_editor::g_is_supported_path(url)) {
                    report += s.rel + " — " + tr("noCoverWriter") + "\n";
                } else {
                    auto editor = album_art_editor::g_open({}, url, abort);
                    editor->set(album_art_ids::cover_front, cover, abort);
                    editor->commit(abort);
                }
            }
            auto stamp = target.put(s.rel, src, e.conflict, abort);
            record(db, e, stamp, "sent");
            ++written;
        };
        const size_t parallelism = std::max(1u, pfc::getOptimalWorkerThreadCount());
        std::deque<PendingUpload> pending;
        size_t completed = 0;
        auto advance = [&] { status.set_progress(++completed, entries.size() + 1); };
        auto uploadNext = [&] {
            auto &upload = pending.front();
            const auto &rel = upload.entry.song.rel;
            status.set_item(rel.c_str());
            try {
                abort.check();
                auto encoded = upload.encoded.valid() ? upload.encoded.get() : EncodedTrack{};
                abort.check();
                send(upload.entry, std::move(encoded));
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &ex) {
                problem(rel, ex);
            }
            pending.pop_front();
            advance();
        };
        auto queueUpload = [&](Entry &entry) {
            if (pending.size() == parallelism)
                uploadNext();
            abort.check();
            pending.emplace_back(entry);
            try {
                pending.back().encoded = encodeAsync(entry.song, device, abort);
            } catch (...) {
                pending.pop_back();
                throw;
            }
            if (pending.size() == 1 && entry.song.mode == Song::copy)
                uploadNext();
        };
        for (auto &[rel, e] : entries) {
            abort.check();
            try {
                auto stamp = target.stat(rel, abort, true);
                if (!stamp) {
                    queueUpload(e);
                    continue;
                }
                auto &s = e.song;
                auto history = db.query(
                    "SELECT identity,signature,stamp FROM track WHERE device=? AND path=?", {scope, rel});
                if (!history.empty() &&
                    history[0] == std::vector<S>{s.identity, s.signature, stamp->key()}) {
                    e.ok = true;
                    ++reused;
                    advance();
                    continue;
                }
                e.conflict = stamp;
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &ex) {
                problem(rel, ex);
                advance();
            }
        }
        while (!pending.empty()) uploadNext();
        auto overwrite = resolveConflicts(entries, target, db, abort);
        completed = entries.size() - overwrite.size();
        status.set_progress(completed, entries.size() + 1);
        for (const auto &rel : overwrite) {
            try {
                queueUpload(entries.at(rel));
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &ex) {
                problem(rel, ex);
                advance();
            }
        }
        while (!pending.empty()) uploadNext();
    }
    void publish(const Manifest &m, Storage &target, Db &db, abort_callback &abort) {
        const auto [content, ready] = m.render();
        const size_t failedPrep = m.total - m.order.size(), failedTransfer = m.order.size() - ready;
        S incomplete;
        if (ready < m.total) {
            incomplete = message("incompletePlaylist", {std::to_string(ready), std::to_string(m.total),
                                 std::to_string(failedPrep), std::to_string(failedTransfer)});
            report += m.name + " — " + incomplete + "\n";
            // Zero successful tracks must never masquerade as an intentionally empty source.
            if (!ready) return;
        }

        auto existing = target.stat(m.name, abort);
        auto history = db.query("SELECT file,stamp FROM exported WHERE device=? AND list=?", {scope, m.id});
        // SQLite NOCASE only folds ASCII. Match the storage backends for Unicode names too.
        auto owners = db.query("SELECT list,file FROM exported WHERE device=? AND list<>?", {scope, m.id});
        std::erase_if(owners, [&](const auto &row) { return !sameName(row[1], m.name); });
        if (!owners.empty()) {
            if (existing) throw std::runtime_error(tr("playlistNameTaken"));
            // Include non-subscribed playlists. Only the main thread may query the host.
            bool live = false;
            fb2k::inMainThreadSynchronous2([&] {
                auto pm = playlist_manager_v5::get();
                for (size_t i = 0; i < pm->get_playlist_count(); ++i) {
                    const auto id = guid(pm->playlist_get_guid(i));
                    for (const auto &owner : owners)
                        if (id == owner[0]) live = true;
                }
            });
            if (live) throw std::runtime_error(tr("playlistNameTaken"));
        }

        const bool same = !history.empty() && sameName(history[0][0], m.name);
        const bool renaming = !history.empty() && !same && !existing;
        const S &previous = renaming ? history[0][0] : m.name;
        auto before = renaming ? target.stat(previous, abort) : existing;
        const S digest = hasher_md5::get()->process_single(content.data(), content.size()).asString().c_str();
        const bool tracked = before && (same || renaming);
        bool owned = tracked && !before->digest.empty() && history[0][1] == before->key();
        // Old records contain only metadata. They are safe to upgrade without a prompt
        // only when the bytes are exactly what we would write.
        if (tracked && !owned && before->digest == digest) {
            auto legacy = *before;
            legacy.digest.clear();
            owned = history[0][1] == legacy.key();
        }
        const bool conflict = before && !owned;
        const bool partialUpdate = !incomplete.empty() && (before || !history.empty());
        if (conflict || partialUpdate) {
            if (automatic) {
                if (conflict) throw std::runtime_error(tr("syncConflict"));
                return;
            }
            S prompt;
            if (conflict) prompt = message("unverifiedPlaylist", {previous}) + "\n\n";
            if (partialUpdate) prompt += incomplete + "\n\n";
            prompt += message("overwritePlaylist", {renaming && before ? previous : m.name});
            if (!confirmPlaylist(prompt)) return;
        }

        abort.check();
        Temp tmp;
        auto src = tmp.dir / L"playlist.m3u8";
        bytes(src, content);
        if (renaming && before) {
            target.rename(previous, m.name, *before, abort);
            existing = target.stat(m.name, abort);
            if (!existing || existing->digest != before->digest)
                throw std::runtime_error(tr("fileChanged"));
        }
        // A pure rename already has the desired bytes. Avoid a second swap on MTP.
        auto done = renaming && existing && existing->digest == digest
                        ? *existing : target.put(m.name, src, existing, abort);
        if (done.digest != digest)
            throw std::runtime_error(tr("fileChanged"));
        // Release an orphaned name only together with a verified, successful replacement.
        db.query("BEGIN IMMEDIATE");
        try {
            for (const auto &owner : owners)
                db.query("DELETE FROM exported WHERE device=? AND list=? AND file=?",
                         {scope, owner[0], owner[1]});
            db.query("INSERT OR REPLACE INTO exported VALUES(?,?,?,?)", {scope, m.id, m.name, done.key()});
            db.query("COMMIT");
        } catch (...) {
            db.query("ROLLBACK");
            throw;
        }
        ++playlists;
    }
    void work(threaded_process_status &status, abort_callback &abort) {
        auto target = connect(device);
        Db db;
        Entries entries;
        std::vector<Manifest> manifests;
        prepareLists(entries, manifests, abort);
        uploadTracks(entries, *target, db, status, abort);
        for (const auto &m : manifests) {
            abort.check();
            try {
                publish(m, *target, db, abort);
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &e) {
                problem(m.name, e);
            }
        }
        status.set_progress(1, 1);
    }
    void run(threaded_process_status &status, abort_callback &abort) override {
        ComScope com;
        try {
            work(status, abort);
        } catch (const exception_aborted &) {
        } catch (const std::exception &e) {
            report += e.what();
        }
    }
    void on_done(HWND, bool cancelled) override {
        busy.erase(device.location);
        S summary = message(cancelled ? "cancelled" : "finished", {device.name}) + "\n" +
                    message("counts", {std::to_string(written), std::to_string(reused),
                                       std::to_string(playlists)});
        if (!report.empty())
            summary += "\n\n" + report;
        try {
            Db db;
            db.query("INSERT INTO report VALUES(?,datetime('now','localtime'),?)", {device.id, summary});
            db.query("DELETE FROM report WHERE device=? AND rowid NOT IN "
                     "(SELECT rowid FROM report WHERE device=? ORDER BY rowid DESC LIMIT 20)",
                     {device.id, device.id});
        } catch (const std::exception &e) {
            console::print(e.what());
        }
        popup_message::g_show(summary.c_str(), "Walkman Sync");
    }
};
} // namespace
bool transferring(const Device &device) { return busy.contains(device.location); }
void start(const Device &device, const std::set<S> &playlists, bool automatic, metadb_handle_list_cref tracks) {
    if (automatic && !device.autoSync) return;
    if (busy.contains(device.location)) {
        if (!automatic)
            popup_message::g_show(tr("busy"), "Walkman Sync");
        return;
    }
    auto task = fb2k::service_new<Transfer>(device, automatic);
    auto pm = playlist_manager_v5::get();
    std::set<S> subscribed = playlists;
    if (tracks.get_count())
        task->lists.emplace_back().items.add_items(tracks);
    else if (playlists.empty())
        for (auto &row :
             Db().query("SELECT list FROM subscription WHERE device=? AND (automatic=1 OR ?='all')",
                        {device.id, automatic ? "auto" : "all"}))
            subscribed.insert(row[0]);
    for (size_t i = 0; i < pm->get_playlist_count(); ++i) {
        auto id = guid(pm->playlist_get_guid(i));
        if (!subscribed.contains(id))
            continue;
        auto &list = task->lists.emplace_back();
        list.id = id;
        pfc::string8 name;
        pm->playlist_get_name(i, name);
        list.name = name.c_str();
        pm->playlist_get_all_items(i, list.items);
    }
    if (task->lists.empty()) {
        if (!automatic)
            popup_message::g_show(tr("noSubscriptions"), "Walkman Sync");
        return;
    }
    busy.insert(device.location);
    try {
        if (!threaded_process::g_run_modeless(task,
                                              threaded_process::flag_show_item |
                                                  threaded_process::flag_show_abort |
                                                  threaded_process::flag_show_progress,
                                              core_api::get_main_window(), device.name.c_str()))
            throw std::runtime_error(tr("startFailed"));
    } catch (...) {
        busy.erase(device.location);
        throw;
    }
}
} // namespace wm
