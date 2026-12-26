// Pictures that become pieces: a logo cut into flat colours, or a photo whose light is told by its thickness.
// The app reads the file, whatever its format, and gives the pixels: a file of 4 bytes each, red, green, blue and how opaque.
#include "util.hpp"

#include <fstream>
#include <numeric>

#include <boost/filesystem.hpp>
#include <tbb/parallel_for.h>

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/Emboss.hpp"

namespace sc {
namespace {
using Slic3r::Polygon;
constexpr int     LARGEST     = 2048;   // pixels on a side
constexpr size_t  MOST_POINTS = 250000; // of the surface of a relief
constexpr double  FINEST      = 0.2;    // mm between them: half of a nozzle
constexpr uint8_t NOTHING = 255, UNKNOWN = 254; // among the colours of a pixel
constexpr uint8_t OPAQUE  = 128;

// One number for each pixel.
template<class T> struct Grid
{
    int            width = 0, height = 0;
    std::vector<T> data;
    Grid() = default;
    Grid(int w, int h, T value = T()) : width(w), height(h), data(size_t(w) * size_t(h), value) {}
    T       &at(int x, int y) { return data[size_t(y) * size_t(width) + size_t(x)]; }
    const T &at(int x, int y) const { return data[size_t(y) * size_t(width) + size_t(x)]; }
    bool     has(int x, int y) const { return x >= 0 && y >= 0 && x < width && y < height; }
};

struct Pixel
{
    uint8_t r = 0, g = 0, b = 0, opaque = 0;
};
using Bitmap = Grid<Pixel>;
using Labels  = Grid<uint8_t>;
using Field   = Grid<float>;

Bitmap read_picture(const json &a)
{
    const int width = a.at("width"), height = a.at("height");
    if (width < 2 || height < 2 || width > LARGEST || height > LARGEST) throw UserError(tr("Invalid value"));
    Bitmap       picture(width, height);
    std::ifstream file(a.at("path").get<std::string>(), std::ios::binary);
    const auto    size = std::streamsize(picture.data.size() * sizeof(Pixel));
    if (!file.read(reinterpret_cast<char *>(picture.data.data()), size)) throw UserError(tr("Invalid value"));
    return picture;
}

void write_picture(const Bitmap &picture, const std::string &path)
{
    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char *>(picture.data.data()), std::streamsize(picture.data.size() * sizeof(Pixel)));
    if (!file) throw UserError(tr("Export failed."));
}

template<class F> void each_row(int height, F row) { tbb::parallel_for(0, height, row); }

// ---- Colours as people see them ---------------------------------------------------------------

using Lab = Vec3f;

Lab to_lab(double r, double g, double b)
{
    auto line = [](double c) { c /= 255.; return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4); };
    auto root = [](double t) { return t > 0.008856 ? std::cbrt(t) : 7.787 * t + 16. / 116.; };
    const double lr = line(r), lg = line(g), lb = line(b);
    const double x = root((0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047), y = root(0.2126 * lr + 0.7152 * lg + 0.0722 * lb),
                 z = root((0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883);
    return Lab(float(116. * y - 16.), float(500. * (x - y)), float(200. * (y - z)));
}

Pixel from_hex(const std::string &text)
{
    unsigned value = 0;
    if (text.size() < 7 || std::sscanf(text.c_str(), "#%06x", &value) != 1) throw UserError(tr("Invalid value"));
    return {uint8_t(value >> 16), uint8_t(value >> 8), uint8_t(value), 255};
}

std::string to_hex(const Vec3d &c)
{
    char text[8];
    std::snprintf(text, sizeof(text), "#%02X%02X%02X", int(std::lround(c.x())), int(std::lround(c.y())), int(std::lround(c.z())));
    return text;
}

// The pixels with 5 bits for each colour, counted: what follows looks at thousands of colours and not at millions of pixels.
struct Bins
{
    static constexpr size_t COUNT = 1u << 15;
    static size_t           of(const Pixel &p) { return size_t(p.r >> 3) << 10 | size_t(p.g >> 3) << 5 | size_t(p.b >> 3); }
};

// Whether the colour is the same all around: not on the edge of something, nor in a photo.
Grid<uint8_t> flat_parts(const Bitmap &picture)
{
    Grid<uint8_t> flat(picture.width, picture.height);
    each_row(picture.height, [&](int y) {
        for (int x = 0; x < picture.width; ++x) {
            const Pixel &p    = picture.at(x, y);
            bool         same = p.opaque >= OPAQUE;
            for (const auto &[dx, dy] : {std::pair{1, 0}, {0, 1}, {-1, 0}, {0, -1}}) {
                if (!same || !picture.has(x + dx, y + dy)) continue;
                const Pixel &q = picture.at(x + dx, y + dy);
                same = q.opaque >= OPAQUE && std::abs(p.r - q.r) + std::abs(p.g - q.g) + std::abs(p.b - q.b) < 24;
            }
            flat.at(x, y) = same;
        }
    });
    return flat;
}

struct Palette
{
    std::vector<Vec3d>  colors;
    std::vector<double> shares;
    double              flat = 0.; // the share of the picture that has just these colours
};

// The colours that tell the picture best: as many as wanted, or as few as do it well.
Palette find_palette(const Bitmap &picture, int wanted, int most)
{
    const Grid<uint8_t> flat   = flat_parts(picture);
    size_t              opaque = 0, even = 0;
    for (size_t i = 0; i < picture.data.size(); ++i) {
        opaque += picture.data[i].opaque >= OPAQUE;
        even += flat.data[i];
    }
    Palette palette;
    if (opaque == 0) return palette;
    // The blurred edges of a logo are not colours of it.
    const bool          only_flat = double(even) > 0.3 * double(opaque);
    std::vector<double> counts(Bins::COUNT, 0.);
    std::vector<Vec3d>  sums(Bins::COUNT, Vec3d::Zero());
    for (size_t i = 0; i < picture.data.size(); ++i) {
        const Pixel &p = picture.data[i];
        if (p.opaque < OPAQUE || (only_flat && !flat.data[i])) continue;
        const size_t bin = Bins::of(p);
        counts[bin] += 1.;
        sums[bin] += Vec3d(p.r, p.g, p.b);
    }
    struct Shade { Vec3d rgb; Lab lab; double count; };
    std::vector<Shade> shades;
    double             total = 0.;
    for (size_t bin = 0; bin < Bins::COUNT; ++bin)
        if (counts[bin] > 0.) {
            const Vec3d rgb = sums[bin] / counts[bin];
            shades.push_back({rgb, to_lab(rgb.x(), rgb.y(), rgb.z()), counts[bin]});
            total += counts[bin];
        }
    std::vector<Lab>   centres = {std::max_element(shades.begin(), shades.end(), [](const Shade &a, const Shade &b) { return a.count < b.count; })->lab};
    std::vector<int>   owner(shades.size(), 0);
    std::vector<Vec3d> means;
    auto               settle_centres = [&] {
        for (int round = 0; round < 12; ++round) {
            std::vector<Vec3d> lab(centres.size(), Vec3d::Zero()), rgb(centres.size(), Vec3d::Zero());
            std::vector<double> weight(centres.size(), 0.);
            for (size_t i = 0; i < shades.size(); ++i) {
                size_t best = 0;
                for (size_t c = 1; c < centres.size(); ++c)
                    if ((shades[i].lab - centres[c]).squaredNorm() < (shades[i].lab - centres[best]).squaredNorm()) best = c;
                owner[i] = int(best);
                lab[best] += shades[i].lab.cast<double>() * shades[i].count;
                rgb[best] += shades[i].rgb * shades[i].count;
                weight[best] += shades[i].count;
            }
            bool moved = false;
            for (size_t c = 0; c < centres.size(); ++c)
                if (weight[c] > 0.) {
                    const Lab next = (lab[c] / weight[c]).cast<float>();
                    moved          = moved || (next - centres[c]).norm() > 0.1f;
                    centres[c]     = next;
                    rgb[c] /= weight[c];
                }
            means = rgb;
            palette.shares.assign(weight.begin(), weight.end());
            if (!moved) break;
        }
    };
    settle_centres();
    const int limit = wanted > 0 ? wanted : most;
    while (int(centres.size()) < limit) {
        // The colour told worst, counting how much of it there is.
        double worst = 0., far = 0.;
        size_t next  = 0;
        for (size_t i = 0; i < shades.size(); ++i) {
            const double distance = (shades[i].lab - centres[size_t(owner[i])]).norm();
            if (distance > 12.) far += shades[i].count;
            if (const double bad = shades[i].count * distance * distance; bad > worst) { worst = bad; next = i; }
        }
        if (worst <= 0. || (wanted <= 0 && far < 0.004 * total)) break;
        centres.push_back(shades[next].lab);
        settle_centres();
    }
    for (size_t i = 0; i < shades.size(); ++i)
        if ((shades[i].lab - centres[size_t(owner[i])]).norm() < 4.f) palette.flat += shades[i].count / total;
    // Greys are never far from each other: those of a photo are many.
    std::vector<double> most_seen;
    for (const Shade &s : shades) most_seen.push_back(s.count / total);
    std::sort(most_seen.rbegin(), most_seen.rend());
    most_seen.resize(std::min(most_seen.size(), size_t(8)));
    palette.flat = std::min(palette.flat, std::accumulate(most_seen.begin(), most_seen.end(), 0.));
    for (size_t c = 0; c < centres.size(); ++c)
        if (palette.shares[c] > 0.) palette.colors.push_back(means[c]);
    palette.shares.erase(std::remove(palette.shares.begin(), palette.shares.end(), 0.), palette.shares.end());
    for (double &share : palette.shares) share /= total;
    return palette;
}

// ---- Which colour each pixel has ---------------------------------------------------------------

// What is not decided takes the colour of a neighbour, the most alike, from one to the next.
void spread(const Bitmap &picture, const std::vector<Lab> &palette, Labels &labels)
{
    std::vector<int> front;
    auto             waits = [&](int x, int y) {
        if (labels.at(x, y) != UNKNOWN) return false;
        for (int dy = -1; dy <= 1; ++dy)
            for (int dx = -1; dx <= 1; ++dx)
                if (labels.has(x + dx, y + dy) && labels.at(x + dx, y + dy) != UNKNOWN) return true;
        return false;
    };
    for (int y = 0; y < labels.height; ++y)
        for (int x = 0; x < labels.width; ++x)
            if (waits(x, y)) front.push_back(y * labels.width + x);
    while (!front.empty()) {
        std::vector<uint8_t> chosen(front.size());
        for (size_t i = 0; i < front.size(); ++i) {
            const int    x = front[i] % labels.width, y = front[i] / labels.width;
            const Pixel &p = picture.at(x, y);
            const Lab    lab = to_lab(p.r, p.g, p.b);
            float        best = std::numeric_limits<float>::max();
            for (int dy = -1; dy <= 1; ++dy)
                for (int dx = -1; dx <= 1; ++dx) {
                    if (!labels.has(x + dx, y + dy)) continue;
                    const uint8_t label = labels.at(x + dx, y + dy);
                    if (label == UNKNOWN) continue;
                    // Next to what is transparent, how opaque it is decides.
                    const float distance = label == NOTHING ? (p.opaque < OPAQUE ? 0.f : 1e6f) : (lab - palette[label]).norm() + (p.opaque < OPAQUE ? 1e3f : 0.f);
                    if (distance < best) { best = distance; chosen[i] = label; }
                }
        }
        for (size_t i = 0; i < front.size(); ++i) labels.data[size_t(front[i])] = chosen[i];
        std::vector<int> next;
        for (int at : front)
            for (int dy = -1; dy <= 1; ++dy)
                for (int dx = -1; dx <= 1; ++dx) {
                    const int x = at % labels.width + dx, y = at / labels.width + dy;
                    if (labels.has(x, y) && labels.at(x, y) == UNKNOWN) next.push_back(y * labels.width + x);
                }
        std::sort(next.begin(), next.end());
        next.erase(std::unique(next.begin(), next.end()), next.end());
        front = std::move(next);
    }
    // A picture that has nothing else.
    std::replace(labels.data.begin(), labels.data.end(), UNKNOWN, NOTHING);
}

// Islands smaller than this many pixels: nothing a nozzle can draw.
void forget_specks(Labels &labels, size_t least)
{
    std::vector<uint8_t> seen(labels.data.size(), 0);
    std::vector<int>     island;
    for (int start = 0; start < int(labels.data.size()); ++start) {
        if (seen[size_t(start)]) continue;
        const uint8_t label = labels.data[size_t(start)];
        island.assign(1, start);
        seen[size_t(start)] = 1;
        for (size_t i = 0; i < island.size(); ++i) {
            const int x = island[i] % labels.width, y = island[i] / labels.width;
            for (const auto &[dx, dy] : {std::pair{1, 0}, {0, 1}, {-1, 0}, {0, -1}})
                if (labels.has(x + dx, y + dy)) {
                    const int next = (y + dy) * labels.width + x + dx;
                    if (!seen[size_t(next)] && labels.data[size_t(next)] == label) { seen[size_t(next)] = 1; island.push_back(next); }
                }
        }
        if (island.size() < least && island.size() < labels.data.size())
            for (int at : island) labels.data[size_t(at)] = UNKNOWN;
    }
}

// Threads of a colour, thinner than three pixels: the soft edges between two others look like that.
void forget_threads(Labels &labels)
{
    Labels core(labels.width, labels.height, 0), kept(labels.width, labels.height, 0);
    each_row(labels.height, [&](int y) {
        for (int x = 0; x < labels.width; ++x) {
            bool inside = labels.at(x, y) != UNKNOWN;
            for (int dy = -1; dy <= 1 && inside; ++dy)
                for (int dx = -1; dx <= 1 && inside; ++dx) inside = !labels.has(x + dx, y + dy) || labels.at(x + dx, y + dy) == labels.at(x, y);
            core.at(x, y) = inside;
        }
    });
    each_row(labels.height, [&](int y) {
        for (int x = 0; x < labels.width; ++x) {
            bool near = false;
            for (int dy = -1; dy <= 1 && !near; ++dy)
                for (int dx = -1; dx <= 1 && !near; ++dx) near = labels.has(x + dx, y + dy) && core.at(x + dx, y + dy) && labels.at(x + dx, y + dy) == labels.at(x, y);
            kept.at(x, y) = near;
        }
    });
    for (size_t i = 0; i < labels.data.size(); ++i)
        if (!kept.data[i]) labels.data[i] = UNKNOWN;
}

// A photo has more light and more colours than a few filaments: its own are brought into what these can show.
struct Range
{
    float dark = 100.f, bright = 0.f, vivid = 0.f;
};

Range range_of(const Bitmap &picture)
{
    std::vector<float> light, vivid;
    for (size_t i = 0; i < picture.data.size(); i += std::max(size_t(1), picture.data.size() / 20000)) {
        const Pixel &p = picture.data[i];
        if (p.opaque < OPAQUE) continue;
        const Lab lab = to_lab(p.r, p.g, p.b);
        light.push_back(lab.x());
        vivid.push_back(lab.tail<2>().norm());
    }
    if (light.empty()) return {};
    std::sort(light.begin(), light.end());
    std::sort(vivid.begin(), vivid.end());
    return {light[light.size() / 50], light[light.size() - 1 - light.size() / 50], vivid[vivid.size() * 9 / 10]};
}

Labels classify(const Bitmap &picture, const std::vector<Lab> &palette, double pixel, bool photo)
{
    Range from, to;
    if (photo) {
        from = range_of(picture);
        for (const Lab &lab : palette) to = {std::min(to.dark, lab.x()), std::max(to.bright, lab.x()), std::max(to.vivid, lab.tail<2>().norm())};
    }
    const bool  brought = photo && from.bright - from.dark > 5.f && to.bright - to.dark > 5.f;
    const float fade    = std::min(1.f, to.vivid / std::max(1.f, from.vivid));
    // Among a few filaments, what tells a photo is how bright they are, more than their tint.
    auto gap = [tint = photo ? 0.25f : 1.f](const Lab &a, const Lab &b) {
        const Lab d = a - b;
        return std::sqrt(d.x() * d.x() + tint * d.tail<2>().squaredNorm());
    };
    std::vector<uint8_t> nearest(Bins::COUNT);
    std::vector<float>   distance(Bins::COUNT);
    tbb::parallel_for(size_t(0), Bins::COUNT, [&](size_t bin) {
        Lab       lab = to_lab(double(bin >> 10 & 31) * 8.23, double(bin >> 5 & 31) * 8.23, double(bin & 31) * 8.23);
        if (brought) lab = Lab(to.dark + (lab.x() - from.dark) / (from.bright - from.dark) * (to.bright - to.dark), lab.y() * fade, lab.z() * fade);
        size_t    best = 0;
        for (size_t c = 1; c < palette.size(); ++c)
            if (gap(lab, palette[c]) < gap(lab, palette[best])) best = c;
        nearest[bin]  = uint8_t(best);
        distance[bin] = gap(lab, palette[best]);
    });
    const Grid<uint8_t> flat = flat_parts(picture);
    Labels              labels(picture.width, picture.height, NOTHING);
    each_row(picture.height, [&](int y) {
        for (int x = 0; x < picture.width; ++x) {
            const Pixel &p = picture.at(x, y);
            if (p.opaque < OPAQUE) continue;
            const size_t bin = Bins::of(p);
            labels.at(x, y)  = photo || flat.at(x, y) || distance[bin] < 10.f ? nearest[bin] : UNKNOWN;
        }
    });
    forget_threads(labels);
    spread(picture, palette, labels);
    forget_specks(labels, size_t(std::ceil(0.4 / (pixel * pixel))));
    spread(picture, palette, labels);
    return labels;
}

// ---- Fields of heights and their contours ------------------------------------------------------

// Softened by this many pixels.
void soften(Field &field, double sigma)
{
    if (sigma < 0.2) return;
    const int          reach = std::max(1, int(std::ceil(3. * sigma)));
    std::vector<float> weights(size_t(reach) + 1);
    float              total = 0.f;
    for (int i = 0; i <= reach; ++i) total += (weights[size_t(i)] = float(std::exp(-0.5 * i * i / (sigma * sigma)))) * (i == 0 ? 1.f : 2.f);
    for (float &w : weights) w /= total;
    auto pass = [&](int dx, int dy) {
        Field out(field.width, field.height);
        each_row(field.height, [&](int y) {
            for (int x = 0; x < field.width; ++x) {
                float sum = 0.f;
                for (int i = -reach; i <= reach; ++i)
                    sum += weights[size_t(std::abs(i))] * field.at(std::clamp(x + i * dx, 0, field.width - 1), std::clamp(y + i * dy, 0, field.height - 1));
                out.at(x, y) = sum;
            }
        });
        field = std::move(out);
    };
    pass(1, 0);
    pass(0, 1);
}

// Where a field goes through one half, in mm, the picture standing on its lower left corner. Marching squares.
ExPolygons contours(const Field &inner, double pixel)
{
    // Nothing around.
    Field field(inner.width + 2, inner.height + 2, 0.f);
    for (int y = 0; y < inner.height; ++y) std::copy_n(&inner.at(0, y), inner.width, &field.at(1, y + 1));
    // The points lie on the sides of the squares: across at (x, y) from (x, y) to (x + 1, y), and down from (x, y) to (x, y + 1).
    const int  width = field.width;
    auto       across = [&](int x, int y) { return (y * width + x) * 2; };
    auto       down   = [&](int x, int y) { return (y * width + x) * 2 + 1; };
    auto       point  = [&](int side) {
        const int   x = side / 2 % width, y = side / 2 / width;
        const float a = field.at(x, y), b = side % 2 == 0 ? field.at(x + 1, y) : field.at(x, y + 1);
        const double t = std::clamp((0.5 - a) / (double(b) - a), 0., 1.);
        // The middle of the first pixel is half a pixel from the edge. What goes around the picture lies on its edge.
        const double px = std::clamp(x - 0.5 + (side % 2 == 0 ? t : 0.), 0., double(inner.width)), py = std::clamp(y - 0.5 + (side % 2 == 0 ? 0. : t), 0., double(inner.height));
        return Point::new_scale(px * pixel, (inner.height - py) * pixel);
    };
    std::unordered_map<int, int> next;
    for (int y = 0; y + 1 < field.height; ++y)
        for (int x = 0; x + 1 < width; ++x) {
            const float a = field.at(x, y), b = field.at(x + 1, y), c = field.at(x + 1, y + 1), d = field.at(x, y + 1);
            const int   kind = (a >= 0.5f) | (b >= 0.5f) << 1 | (c >= 0.5f) << 2 | (d >= 0.5f) << 3;
            if (kind == 0 || kind == 15) continue;
            const int top = across(x, y), right = down(x + 1, y), bottom = across(x, y + 1), left = down(x, y);
            switch (kind) { // what is inside stays on the same hand
            case 1: next[left] = top; break;
            case 2: next[top] = right; break;
            case 3: next[left] = right; break;
            case 4: next[right] = bottom; break;
            case 6: next[top] = bottom; break;
            case 7: next[left] = bottom; break;
            case 8: next[bottom] = left; break;
            case 9: next[bottom] = top; break;
            case 11: next[bottom] = right; break;
            case 12: next[right] = left; break;
            case 13: next[right] = top; break;
            case 14: next[top] = left; break;
            default: {
                const bool joined = (a + b + c + d) / 4.f >= 0.5f;
                if (kind == 5) {
                    next[left]  = joined ? bottom : top;
                    next[right] = joined ? top : bottom;
                } else {
                    next[top]    = joined ? left : right;
                    next[bottom] = joined ? right : left;
                }
            }
            }
        }
    Polygons loops;
    while (!next.empty()) {
        Polygon loop;
        int     side = next.begin()->first;
        for (auto at = next.find(side); at != next.end(); at = next.find(side)) {
            loop.points.push_back(point(side));
            side = at->second;
            next.erase(at);
        }
        if (loop.points.size() > 2) loops.push_back(std::move(loop));
    }
    ExPolygons shapes = union_ex(loops, ClipperLib::pftEvenOdd);
    ExPolygons simple;
    for (const ExPolygon &shape : shapes) append(simple, shape.simplify(scale_(0.015)));
    simple.erase(std::remove_if(simple.begin(), simple.end(), [](const ExPolygon &s) { return s.area() < scale_(0.3) * scale_(0.3); }), simple.end());
    return simple;
}

// A flat piece of this shape between two heights.
TriangleMesh slab(const ExPolygons &shape, double low, double high)
{
    indexed_triangle_set mesh = Emboss::polygons2model(shape, Emboss::ProjectScale(std::make_unique<Emboss::ProjectZ>((high - low) / SCALING_FACTOR), SCALING_FACTOR));
    its_translate(mesh, Vec3f(0.f, 0.f, float(low)));
    return TriangleMesh(std::move(mesh));
}

// ---- What the user asked for ---------------------------------------------------------------------

struct Ink
{
    Pixel       color, shown; // in the picture, and once printed
    int         slot = 0;     // 0 when it is not printed
    std::string name;
};

struct Request
{
    std::string      kind;
    Bitmap          picture;
    double           size = 80., pixel = 0.1; // mm: width of the picture, and of one pixel
    std::vector<Ink> inks;                    // from the lowest
    bool             stacked = true, photo = false, invert = false, stand = false;
    double           thick = 0.6, base = 0., margin = 0., low = 0.8, high = 2.8, smooth = 0., frame = 0.;
    std::string      base_shape;
    Ink              under;

    explicit Request(const json &a) : kind(a.at("kind")), picture(read_picture(a))
    {
        auto between = [&](const char *key, double value, double least, double most) {
            const double given = a.value(key, value);
            if (!(given >= least && given <= most)) throw UserError(tr("Value is out of range."));
            return given;
        };
        auto ink = [](const json &i) {
            const std::string color = i.at("color");
            return Ink{from_hex(color), from_hex(i.value("shown", color)), i.value("slot", 1), i.value("name", std::string())};
        };
        size   = between("size", 80., 2., 2000.);
        pixel  = size / picture.width;
        thick  = between("thick", 0.6, 0.05, 100.);
        base   = between("base", 0., 0., 100.);
        margin = between("margin", 0., 0., 100.);
        low    = between("low", 0.8, 0.05, 100.);
        high   = between("high", 2.8, 0.1, 200.);
        smooth = between("smooth", 0., 0., 20.);
        frame  = between("frame", 0., 0., 100.);
        if (high < low) throw UserError(tr("Value is out of range."));
        stacked    = a.value("stacked", true);
        photo      = a.value("photo", false);
        invert     = a.value("invert", false);
        stand      = a.value("stand", false);
        base_shape = a.value("baseShape", std::string("outline"));
        for (const json &i : a.value("inks", json::array())) inks.push_back(ink(i));
        if (inks.size() > 32) throw UserError(tr("Invalid value"));
        if (a.contains("under")) under = ink(a["under"]);
        if (smooth > 0. && kind == "colors") blur_colors();
    }

    bool colors() const { return kind == "colors"; }

    void blur_colors()
    {
        for (uint8_t Pixel::*channel : {&Pixel::r, &Pixel::g, &Pixel::b}) {
            Field field(picture.width, picture.height);
            for (size_t i = 0; i < field.data.size(); ++i) field.data[i] = picture.data[i].*channel;
            soften(field, smooth / pixel);
            for (size_t i = 0; i < field.data.size(); ++i) picture.data[i].*channel = uint8_t(std::clamp(std::lround(field.data[i]), 0l, 255l));
        }
    }

    Labels labels() const
    {
        std::vector<Lab> palette;
        for (const Ink &i : inks) palette.push_back(to_lab(i.color.r, i.color.g, i.color.b));
        if (palette.empty()) throw UserError(tr("Invalid value"));
        return classify(picture, palette, pixel, photo);
    }

    // The colours that are printed, from the lowest: those that share a filament are one.
    std::vector<int> levels() const
    {
        std::vector<int> slots;
        for (const Ink &i : inks)
            if (i.slot > 0 && std::find(slots.begin(), slots.end(), i.slot) == slots.end()) slots.push_back(i.slot);
        return slots;
    }

    // From 0, the thinnest, to 1.
    Field light() const
    {
        Field field(picture.width, picture.height);
        each_row(picture.height, [&](int y) {
            for (int x = 0; x < picture.width; ++x) {
                const Pixel &p = picture.at(x, y);
                // What is transparent is white when the thickness is dark, and the other way round.
                const float paper = invert ? 1.f : 0.f, seen = (0.299f * p.r + 0.587f * p.g + 0.114f * p.b) / 255.f, opaque = p.opaque / 255.f;
                field.at(x, y) = seen * opaque + paper * (1.f - opaque);
            }
        });
        soften(field, smooth / pixel);
        // The whole thickness serves, whatever the light of the photo. A few pixels do not decide.
        std::vector<size_t> steps(1024, 0);
        for (float v : field.data) ++steps[size_t(std::clamp(v, 0.f, 1.f) * 1023.f)];
        auto rank = [&](double share) {
            size_t left = size_t(share * double(field.data.size()));
            for (size_t i = 0; i < steps.size(); ++i) {
                if (steps[i] > left) return float(i) / 1023.f;
                left -= steps[i];
            }
            return 1.f;
        };
        const float dark = rank(0.005), bright = rank(0.995);
        for (float &v : field.data) {
            v = bright - dark < 0.02f ? 0.5f : std::clamp((v - dark) / (bright - dark), 0.f, 1.f);
            if (invert) v = 1.f - v;
        }
        return field;
    }
};

struct Sheet
{
    ExPolygons  shape;
    double      low, high;
    int         slot;
    std::string name;
};

// Of the lines that are drawn, the share that no nozzle can: thinner than this.
double lost_lines(const std::vector<Sheet> &slabs, double nozzle)
{
    double all = 0., lost = 0.;
    for (const Sheet &s : slabs) {
        const double whole = area(s.shape);
        all += whole;
        lost += std::max(0., whole - area(opening_ex(s.shape, scale_(0.45 * nozzle))));
    }
    return all > 0. ? lost / all : 0.;
}

std::vector<Sheet> slabs_of(const Request &wanted, const Labels &labels)
{
    const std::vector<int> levels = wanted.levels();
    if (levels.empty()) throw UserError("picture-empty");
    std::vector<int> level_of(256, -1);
    for (size_t i = 0; i < wanted.inks.size(); ++i)
        if (wanted.inks[i].slot > 0) level_of[i] = int(std::find(levels.begin(), levels.end(), wanted.inks[i].slot) - levels.begin());
    auto shape_of = [&](auto chosen) {
        Field field(labels.width, labels.height, 0.f);
        for (size_t i = 0; i < labels.data.size(); ++i) field.data[i] = chosen(level_of[labels.data[i]]) ? 1.f : 0.f;
        soften(field, std::max(0.8, 0.06 / wanted.pixel));
        return contours(field, wanted.pixel);
    };
    auto name_of = [&](int slot) {
        for (const Ink &i : wanted.inks)
            if (i.slot == slot) return i.name;
        return std::string();
    };
    std::vector<Sheet> slabs;
    const ExPolygons  all = shape_of([](int level) { return level >= 0; });
    if (all.empty()) throw UserError("picture-empty");
    double z = 0.;
    if (wanted.base > 0.) {
        ExPolygons under;
        if (wanted.base_shape == "plate") {
            const BoundingBox box = get_extents(all);
            Polygon           whole = box.polygon();
            under                   = offset_ex(whole, float(scale_(wanted.margin)), ClipperLib::jtRound);
            if (wanted.margin <= 0.) under = {ExPolygon(whole)};
        } else {
            // Without the holes that are too small to look like some.
            under = closing_ex(offset_ex(all, float(scale_(wanted.margin)), ClipperLib::jtRound), scale_(1.));
        }
        slabs.push_back({std::move(under), 0., wanted.base, std::max(1, wanted.under.slot), wanted.under.name});
        z = wanted.base;
    }
    std::vector<ExPolygons> shapes(levels.size());
    tbb::parallel_for(size_t(0), levels.size(), [&](size_t i) {
        shapes[i] = i == 0 && wanted.stacked ? all : shape_of([&](int level) { return wanted.stacked ? level >= int(i) : level == int(i); });
    });
    for (size_t i = 0; i < levels.size(); ++i) {
        if (shapes[i].empty()) continue;
        slabs.push_back({std::move(shapes[i]), z, z + wanted.thick, levels[i], name_of(levels[i])});
        if (wanted.stacked) z += wanted.thick;
    }
    return slabs;
}

// The thickness at each point of the surface, in mm, with its frame. The first row is that of the top of the picture.
struct Surface
{
    Field  heights;
    double step = 0.2; // mm between two points
};

Surface surface_of(const Request &wanted)
{
    const Field  light = wanted.light();
    const double wide = wanted.size, high = wanted.pixel * wanted.picture.height, f = wanted.frame;
    Surface      made;
    made.step        = std::max({FINEST, std::sqrt((wide + 2. * f) * (high + 2. * f) / double(MOST_POINTS)), wanted.pixel * 0.5});
    const int width  = std::max(2, int(std::lround((wide + 2. * f) / made.step)) + 1), height = std::max(2, int(std::lround((high + 2. * f) / made.step)) + 1);
    made.heights     = Field(width, height, float(wanted.high));
    // The mean of the pixels around the point, so that nothing thin is missed.
    const double half = std::max(0.5, 0.5 * made.step / wanted.pixel);
    each_row(height, [&](int y) {
        for (int x = 0; x < width; ++x) {
            const double px = (x * made.step - f) / wanted.pixel, py = (y * made.step - f) / wanted.pixel;
            if (f > 0. && (px < 0. || py < 0. || px > light.width || py > light.height)) continue;
            double sum = 0., count = 0.;
            for (int v = int(std::floor(py - half)); v <= int(std::ceil(py + half)); ++v)
                for (int u = int(std::floor(px - half)); u <= int(std::ceil(px + half)); ++u) {
                    const double w = std::max(0., std::min(u + 1., px + half) - std::max(double(u), px - half)) * std::max(0., std::min(v + 1., py + half) - std::max(double(v), py - half));
                    if (w <= 0.) continue;
                    sum += w * light.at(std::clamp(u, 0, light.width - 1), std::clamp(v, 0, light.height - 1));
                    count += w;
                }
            made.heights.at(x, y) = float(wanted.low + (wanted.high - wanted.low) * (count > 0. ? sum / count : 0.));
        }
    });
    return made;
}

// Closed: the surface, a flat back and what joins them.
TriangleMesh relief(const Surface &surface)
{
    const Field         &h = surface.heights;
    indexed_triangle_set mesh;
    const int            count = h.width * h.height;
    mesh.vertices.reserve(size_t(count) + 2 * size_t(h.width + h.height));
    mesh.indices.reserve(2 * size_t(count) + 6 * size_t(h.width + h.height));
    auto place = [&](int x, int y, float z) { return stl_vertex(float(x * surface.step), float((h.height - 1 - y) * surface.step), z); };
    for (int y = 0; y < h.height; ++y)
        for (int x = 0; x < h.width; ++x) mesh.vertices.push_back(place(x, y, h.at(x, y)));
    auto top = [&](int x, int y) { return y * h.width + x; };
    for (int y = 0; y + 1 < h.height; ++y)
        for (int x = 0; x + 1 < h.width; ++x) {
            const int a = top(x, y), b = top(x + 1, y), c = top(x + 1, y + 1), d = top(x, y + 1);
            // Along the side that bends the least: an edge of the picture stays straight.
            if (std::abs(h.at(x, y) - h.at(x + 1, y + 1)) <= std::abs(h.at(x + 1, y) - h.at(x, y + 1))) {
                mesh.indices.emplace_back(a, d, c);
                mesh.indices.emplace_back(a, c, b);
            } else {
                mesh.indices.emplace_back(a, d, b);
                mesh.indices.emplace_back(b, d, c);
            }
        }
    // Around, seen from above, against the clock from the upper left corner.
    std::vector<std::pair<int, int>> edge;
    for (int y = 0; y < h.height - 1; ++y) edge.emplace_back(0, y);
    for (int x = 0; x < h.width - 1; ++x) edge.emplace_back(x, h.height - 1);
    for (int y = h.height - 1; y > 0; --y) edge.emplace_back(h.width - 1, y);
    for (int x = h.width - 1; x > 0; --x) edge.emplace_back(x, 0);
    const int first = int(mesh.vertices.size()), around = int(edge.size());
    for (const auto &[x, y] : edge) mesh.vertices.push_back(place(x, y, 0.f));
    const int middle = int(mesh.vertices.size());
    mesh.vertices.push_back(stl_vertex(float((h.width - 1) * surface.step / 2.), float((h.height - 1) * surface.step / 2.), 0.f));
    for (int i = 0; i < around; ++i) {
        const int j = (i + 1) % around, a = top(edge[size_t(i)].first, edge[size_t(i)].second), b = top(edge[size_t(j)].first, edge[size_t(j)].second);
        mesh.indices.emplace_back(first + i, first + j, b);
        mesh.indices.emplace_back(first + i, b, a);
        mesh.indices.emplace_back(first + j, first + i, middle);
    }
    return TriangleMesh(std::move(mesh));
}

// ---- What it will look like ------------------------------------------------------------------------

Pixel lit(const Pixel &color, double light)
{
    auto part = [&](uint8_t c) { return uint8_t(std::clamp(light <= 1. ? c * light : 255. - (255. - c) * (2. - light), 0., 255.)); };
    return {part(color.r), part(color.g), part(color.b), 255};
}

// How much light a slope takes, that comes from the upper left; 1 where it is flat. In mm for one pixel.
double slope_light(const Field &heights, int x, int y, double pixel)
{
    const double dx = (heights.at(std::min(x + 1, heights.width - 1), y) - heights.at(std::max(x - 1, 0), y)) / (2. * pixel),
                 dy = (heights.at(x, std::min(y + 1, heights.height - 1)) - heights.at(x, std::max(y - 1, 0))) / (2. * pixel);
    return std::clamp(1. + 0.35 * (dx + dy) / std::sqrt(1. + 0.3 * (dx * dx + dy * dy)), 0.35, 1.6);
}

// Calls put(x, y) for each pixel whose middle is in the shape. The corner is that of the top left, in mm.
template<class Put> void fill(const ExPolygons &shapes, const Vec2d &corner, double pixel, const Bitmap &on, Put put)
{
    std::vector<std::vector<double>> sides(size_t(on.height));
    auto cross = [&](const Polygon &loop) {
        for (size_t i = 0; i < loop.points.size(); ++i) {
            const Vec2d  a = unscaled(loop.points[i]), b = unscaled(loop.points[(i + 1) % loop.points.size()]);
            const double from = (corner.y() - a.y()) / pixel - 0.5, to = (corner.y() - b.y()) / pixel - 0.5;
            for (int y = std::max(0, int(std::ceil(std::min(from, to)))); y < std::min(double(on.height), std::max(from, to)); ++y)
                sides[size_t(y)].push_back((a.x() + (b.x() - a.x()) * (y - from) / (to - from) - corner.x()) / pixel - 0.5);
        }
    };
    for (const ExPolygon &shape : shapes) {
        cross(shape.contour);
        for (const Polygon &hole : shape.holes) cross(hole);
    }
    each_row(on.height, [&](int y) {
        std::vector<double> &row = sides[size_t(y)];
        std::sort(row.begin(), row.end());
        for (size_t i = 0; i + 1 < row.size(); i += 2)
            for (int x = std::max(0, int(std::ceil(row[i]))); x < std::min(double(on.width), row[i + 1]); ++x) put(x, y);
    });
}

// From above, with a light on the left. It is drawn from the pieces themselves: what is not printed is not there.
Bitmap look_of(const Request &wanted, const std::vector<Sheet> &sheets)
{
    const BoundingBox box   = get_extents(sheets.front().shape);
    const Vec2d       size  = unscaled(box.size()), corner(unscaled(box.min.x()), unscaled(box.max.y()));
    const double      pixel = std::max(size.x(), size.y()) / 1000.;
    Bitmap            out(std::max(1, int(std::ceil(size.x() / pixel))), std::max(1, int(std::ceil(size.y() / pixel))));
    Field             heights(out.width, out.height, 0.f);
    for (const Sheet &sheet : sheets) {
        Pixel color = wanted.under.shown;
        if (&sheet != &sheets.front() || wanted.base <= 0.)
            for (const Ink &i : wanted.inks)
                if (i.slot == sheet.slot) {
                    color = i.shown;
                    break;
                }
        color.opaque = 255;
        fill(sheet.shape, corner, pixel, out, [&](int x, int y) {
            out.at(x, y)     = color;
            heights.at(x, y) = float(sheet.high);
        });
    }
    soften(heights, 1.5);
    each_row(out.height, [&](int y) {
        for (int x = 0; x < out.width; ++x)
            if (Pixel &p = out.at(x, y); p.opaque > 0) p = lit(p, slope_light(heights, x, y, pixel));
    });
    return out;
}

Bitmap look_of(const Request &wanted, const Surface &surface)
{
    const Field &heights = surface.heights;
    Bitmap       out(heights.width, heights.height);
    if (wanted.kind == "light") { // with a lamp behind it
        const double range = std::max(0.01, wanted.high - wanted.low);
        for (size_t i = 0; i < out.data.size(); ++i) {
            const double through = 1. - 0.92 * (heights.data[i] - wanted.low) / range;
            out.data[i] = {uint8_t(255. * std::min(1., through * 1.02)), uint8_t(247. * through), uint8_t(226. * std::pow(through, 1.15)), 255};
        }
        return out;
    }
    const Pixel shown = wanted.inks.empty() ? Pixel{230, 230, 230, 255} : wanted.inks.front().shown;
    each_row(out.height, [&](int y) {
        for (int x = 0; x < out.width; ++x) out.at(x, y) = lit(shown, slope_light(heights, x, y, surface.step));
    });
    return out;
}

// The shapes as a drawing, in mm: what engraves drawings on objects takes it from there.
void write_svg(const std::vector<Sheet> &slabs, double width, double height, const std::string &path)
{
    std::ofstream file(path);
    file << "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"" << width << "mm\" height=\"" << height << "mm\" viewBox=\"0 0 " << width << ' ' << height << "\"><path fill-rule=\"evenodd\" d=\"";
    char text[64];
    auto draw = [&](const Polygon &loop) {
        for (size_t i = 0; i < loop.points.size(); ++i) {
            std::snprintf(text, sizeof(text), "%c%.3f %.3f", i == 0 ? 'M' : 'L', unscaled(loop.points[i].x()), height - unscaled(loop.points[i].y()));
            file << text;
        }
        file << 'Z';
    };
    for (const Sheet &s : slabs)
        for (const ExPolygon &shape : s.shape) {
            draw(shape.contour);
            for (const Polygon &hole : shape.holes) draw(hole);
        }
    file << "\"/></svg>\n";
    if (!file) throw UserError(tr("Export failed."));
}
} // namespace

void Engine::register_picture()
{
    // {path, width, height, count?}: its main colours, the most present first. flat: how much it looks like a logo and not like a photo,
    // from 0 to 1; back: the colour that goes around it.
    m_methods["picture.colors"] = [](const json &a) {
        const Bitmap picture = read_picture(a);
        const Palette palette = find_palette(picture, std::clamp(a.value("count", 0), 0, 16), 6);
        json          colors  = json::array();
        std::vector<Lab> labs;
        for (size_t i = 0; i < palette.colors.size(); ++i) {
            const Vec3d &c = palette.colors[i];
            colors.push_back({{"color", to_hex(c)}, {"share", palette.shares[i]}});
            labs.push_back(to_lab(c.x(), c.y(), c.z()));
        }
        std::vector<size_t> edge(labs.size(), 0);
        size_t              around = 0;
        auto                look   = [&](const Pixel &p) {
            ++around;
            if (p.opaque < OPAQUE || labs.empty()) return;
            const Lab lab  = to_lab(p.r, p.g, p.b);
            size_t    best = 0;
            for (size_t c = 1; c < labs.size(); ++c)
                if ((lab - labs[c]).squaredNorm() < (lab - labs[best]).squaredNorm()) best = c;
            ++edge[best];
        };
        for (int x = 0; x < picture.width; ++x) { look(picture.at(x, 0)); look(picture.at(x, picture.height - 1)); }
        for (int y = 0; y < picture.height; ++y) { look(picture.at(0, y)); look(picture.at(picture.width - 1, y)); }
        json result = {{"colors", colors}, {"flat", palette.flat}, {"back", nullptr}};
        for (size_t c = 0; c < labs.size(); ++c)
            if (labs.size() > 1 && edge[c] * 10 > around * 6) result["back"] = c;
        return result;
    };
    // The same request as picture.add, and to: a file that gets the pixels of what it will look like, seen from above. thin: the share of what is drawn that
    // is too thin for the nozzle.
    m_methods["picture.look"] = [this](const json &a) {
        const Request wanted(a);
        json          size;
        double        thin = 0.;
        Bitmap        look;
        if (wanted.colors()) {
            const std::vector<Sheet> sheets = slabs_of(wanted, wanted.labels());
            look                            = look_of(wanted, sheets);
            thin                            = lost_lines(sheets, m_presets->printers.get_edited_preset().config.option<ConfigOptionFloats>("nozzle_diameter")->values.front());
            const BoundingBox box           = get_extents(sheets.front().shape);
            size                            = {unscaled(box.size().x()), unscaled(box.size().y()), sheets.back().high};
        } else {
            const Surface surface = surface_of(wanted);
            look                  = look_of(wanted, surface);
            const double x = (look.width - 1) * surface.step, y = (look.height - 1) * surface.step;
            size = wanted.stand ? json{x, wanted.high, y} : json{x, y, wanted.high};
        }
        write_picture(look, a.at("to"));
        return json{{"width", look.width}, {"height", look.height}, {"size", size}, {"thin", thin}};
    };
    // The same colours as the shape of a drawing, in the file "to": what engraves drawings takes it from there.
    m_methods["picture.svg"] = [](const json &a) {
        json asked = a;
        asked["kind"] = "colors";
        asked["stacked"] = true;
        asked["base"] = 0.;
        const Request     wanted(asked);
        std::vector<Sheet> slabs = slabs_of(wanted, wanted.labels());
        slabs.resize(1);
        write_svg(slabs, wanted.size, wanted.pixel * wanted.picture.height, a.at("to"));
        return json(true);
    };
    // {path, width, height: the pixels; kind: "colors", "relief" or "light"; size: width in mm; name}
    // colors: inks [{color, slot: 0 for what is not printed, name}] from the lowest, stacked: each on the one before, or else side by side;
    //   thick: of each; base, baseShape: "outline" or "plate", margin, under {color, slot, name}; photo, smooth.
    // relief, light: low, high: thickness of what is dark and of what is bright, invert, smooth, frame; stand: upright; inks: one.
    m_methods["picture.add"] = edit("Add picture", [this](const json &a) {
        const Request     wanted(a);
        const std::string name = a.value("name", std::string("Image"));
        std::vector<std::pair<TriangleMesh, Sheet>> parts;
        if (wanted.colors())
            for (Sheet &s : slabs_of(wanted, wanted.labels())) {
                TriangleMesh mesh = slab(s.shape, s.low, s.high);
                parts.emplace_back(std::move(mesh), std::move(s));
            }
        else {
            TriangleMesh mesh = relief(surface_of(wanted));
            if (wanted.stand) mesh.rotate_x(float(PI / 2.));
            parts.emplace_back(std::move(mesh), Sheet{{}, 0., 0., wanted.inks.empty() ? 1 : std::max(1, wanted.inks.front().slot), name});
        }
        leave_file();
        ModelObject *object = m_model.add_object();
        object->name        = name;
        object->config.set("extruder", parts.front().second.slot);
        for (auto &[mesh, part] : parts) {
            ModelVolume *volume = object->add_volume(std::move(mesh));
            volume->name        = part.name.empty() ? name : part.name;
            volume->config.set("extruder", part.slot);
            volume->source.is_from_builtin_objects = true;
        }
        if (wanted.kind == "light") {
            // Full: the light goes through plastic only, and not through a pattern.
            ConfigSubstitutionContext quietly(ForwardCompatibilitySubstitutionRule::EnableSilent);
            object->config.set_deserialize("sparse_infill_density", "100%", quietly);
            if (wanted.stand) {
                object->config.set_deserialize("brim_type", "outer_only", quietly);
                object->config.set_deserialize("brim_width", "5", quietly);
            }
        }
        place_new({object});
    });
}
} // namespace sc
