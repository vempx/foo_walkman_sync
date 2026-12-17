#pragma once
#include <windows.h>
#include <map>
#include <optional>
#include <string>

namespace wm {
// A single WPD session owns the index. Never use the snapshot to authorize replacement.
template <class Object> class DirectoryIndex {
    using Id = std::string;
    struct Less {
        bool operator()(const std::wstring &a, const std::wstring &b) const {
            return CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_LESS_THAN;
        }
    };
    using Folder = std::map<std::wstring, Object, Less>;
    std::map<Id, Folder> folders;

  public:
    template <class Enumerate, class Fetch, class Name>
    std::optional<Object> find(const Id &parent, const std::wstring &name, bool cached,
                               Enumerate children, Fetch fetch, Name filename) {
        auto it = folders.find(parent);
        if (!cached || it == folders.end()) {
            Folder fresh;
            for (const auto &id : children(parent)) {
                auto object = fetch(id);
                auto key = filename(object);
                fresh.try_emplace(std::move(key), std::move(object));
            }
            it = folders.insert_or_assign(parent, std::move(fresh)).first;
        }
        auto match = it->second.find(name);
        if (match == it->second.end()) return {};
        return match->second;
    }
    void added(const Id &parent, const std::wstring &name, const Object &object) {
        if (auto it = folders.find(parent); it != folders.end())
            it->second.insert_or_assign(name, object);
    }
    void invalidate(const Id &parent) { folders.erase(parent); }
};
} // namespace wm
