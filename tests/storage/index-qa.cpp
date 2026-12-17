// Count directory calls against the production cache without opening a WPD device.
#include "../../src/storage/directory_index.h"
#include <cassert>
#include <iostream>
#include <vector>

struct Item {
    std::wstring name;
    int version;
};

int main() {
    for (int n : {10, 100, 1000}) {
        std::vector<Item> files;
        std::vector<int> ids;
        for (int i = 0; i < n; ++i) {
            files.push_back({L"Song" + std::to_wstring(i), 1});
            ids.push_back(i);
        }
        int listings = 0, properties = 0;
        auto children = [&](const std::string &) { ++listings; return ids; };
        auto read = [&](int i) { ++properties; return files.at(i); };

        // Former Session::find enumerated all IDs, then fetched properties until the first hit.
        for (const auto &file : files)
            for (int id : children("music"))
                if (read(id).name == file.name) break;
        std::cout << n << " tracks: EnumObjects/GetValues " << listings << "/" << properties;
        assert(listings == n && properties == n * (n + 1) / 2);
        listings = properties = 0;
        wm::DirectoryIndex<Item> index;
        auto lookup = [&](const std::wstring &name, bool cached = true) {
            return index.find("music", name, cached, children, read, [](const Item &i) { return i.name; });
        };
        for (const auto &file : files) assert(lookup(file.name)->version == 1);
        assert(lookup(L"sOnG0") && !lookup(L"new"));
        assert(listings == 1 && properties == n);
        std::cout << " -> " << listings << "/" << properties << "\n";
        index.added("music", L"new", {L"new", 1});
        assert(lookup(L"NEW") && listings == 1);
        files[0].version = 2;
        assert(lookup(L"song0", false)->version == 2 && listings == 2);
        assert(!lookup(L"new"));
        files[0].name = L"renamed";
        index.invalidate("music");
        assert(!lookup(L"Song0") && lookup(L"Renamed"));
        ids.erase(ids.begin());
        index.invalidate("music");
        assert(!lookup(L"Renamed"));
        // An incomplete enumeration must never become a cached miss.
        index.invalidate("music");
        try {
            index.find("music", L"Song1", true, children,
                       [](int) -> Item { throw 1; }, [](const Item &i) { return i.name; });
            assert(false);
        } catch (int) {}
        assert(lookup(L"Song1"));
    }
    std::cout << "PASS lookup, add, fresh check, rename, delete and failed enumeration\n";
}
