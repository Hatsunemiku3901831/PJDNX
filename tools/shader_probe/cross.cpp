// Batch diagnostic for NXNative's vendored SPIRV-Cross backend (MSL 3.2).
// The launcher supplies a private directory of already validated JP stages.
#include "spirv_msl.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>

namespace fs = std::filesystem;

static void translate(const fs::path &path, const fs::path &output) {
    const auto bytes = fs::file_size(path);
    if (bytes < 20 || bytes % 4 || bytes > (64u << 20))
        throw std::runtime_error("invalid SPIR-V size");
    std::vector<uint32_t> words(bytes / 4);
    std::ifstream stream(path, std::ios::binary);
    if (!stream.read(reinterpret_cast<char *>(words.data()), bytes))
        throw std::runtime_error("failed reading SPIR-V");
    spirv_cross::CompilerMSL compiler(std::move(words));
    auto options = compiler.get_msl_options();
    options.set_msl_version(3, 2, 0);
    options.argument_buffers = true;
    options.texture_buffer_native = true;
    options.pad_fragment_output_components = true;
    compiler.set_msl_options(options);
    const auto source = compiler.compile();
    std::ofstream result(output / (path.stem().string() + ".metal"));
    result.exceptions(std::ios::badbit | std::ios::failbit);
    result << source;
    result.close();
}

int main(int argc, char **argv) {
    if (argc != 3)
        return 2;
    fs::create_directory(argv[2]);
    size_t count = 0;
    for (const auto &entry : fs::directory_iterator(argv[1])) {
        if (entry.path().extension() != ".spv")
            continue;
        try {
            translate(entry.path(), argv[2]);
            ++count;
        } catch (const std::exception &exc) {
            std::cerr << entry.path() << " " << exc.what() << '\n';
            return 1;
        }
    }
    std::cout << count << " sources\n";
    return 0;
}
