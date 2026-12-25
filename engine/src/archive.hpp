// Reading a zip archive: project files, downloads with several models, profiles of the desktop.
#pragma once
#include <string>
#include <vector>

#include "libslic3r/miniz_extension.hpp"

namespace sc {
class Archive
{
public:
    struct Entry
    {
        unsigned    index;
        std::string path; // in the archive
        uint64_t    bytes;
    };

    explicit Archive(const std::string &path)
    {
        mz_zip_zero_struct(&m_zip);
        m_open = Slic3r::open_zip_reader(&m_zip, path);
    }
    ~Archive()
    {
        if (m_open) Slic3r::close_zip_reader(&m_zip);
    }
    Archive(const Archive &)            = delete;
    Archive &operator=(const Archive &) = delete;
    explicit operator bool() const { return m_open; }

    // Without folders, nor what systems leave behind.
    std::vector<Entry> files()
    {
        std::vector<Entry> found;
        for (mz_uint i = 0; m_open && i < mz_zip_reader_get_num_files(&m_zip); ++i) {
            mz_zip_archive_file_stat stat;
            if (!mz_zip_reader_file_stat(&m_zip, i, &stat) || stat.m_is_directory) continue;
            Entry entry{i, stat.m_filename, stat.m_uncomp_size};
            if (const std::string name = name_of(entry); !name.empty() && name.front() != '.' && entry.path.rfind("__MACOSX", 0) != 0) found.push_back(std::move(entry));
        }
        return found;
    }
    static std::string name_of(const Entry &entry) { return entry.path.substr(entry.path.find_last_of("/\\") + 1); }

    std::string text(std::string path)
    {
        if (!path.empty() && path.front() == '/') path.erase(0, 1);
        const int index = m_open ? mz_zip_reader_locate_file(&m_zip, path.c_str(), nullptr, 0) : -1;
        return index < 0 ? std::string() : text(unsigned(index));
    }
    std::string text(unsigned index)
    {
        size_t      size   = 0;
        void       *memory = mz_zip_reader_extract_to_heap(&m_zip, index, &size, 0);
        std::string data   = memory == nullptr ? std::string() : std::string(static_cast<char *>(memory), size);
        mz_free(memory);
        return data;
    }
    bool extract(unsigned index, const std::string &target) { return mz_zip_reader_extract_to_file(&m_zip, index, target.c_str(), 0) != 0; }

private:
    mz_zip_archive m_zip;
    bool           m_open = false;
};
} // namespace sc
