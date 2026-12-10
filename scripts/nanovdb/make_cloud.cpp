// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

// Writes content/volumes/cloud.nvdb, a cumulus-like cloud: an ellipsoid of
// 96 x 64 x 48 voxels whose density a few octaves of value noise erode,
// deterministic, with voxels of 0.125 m.
#include <nanovdb/tools/CreateNanoGrid.h>
#include <nanovdb/io/IO.h>
#include <cmath>
#include <cstdint>

static float hash(int x, int y, int z)
{
    uint32_t h = static_cast<uint32_t>(x) * 374761393u + static_cast<uint32_t>(y) * 668265263u +
                 static_cast<uint32_t>(z) * 2147483647u;
    h = (h ^ (h >> 13u)) * 1274126177u;
    return static_cast<float>((h ^ (h >> 16u)) & 0xffffu) / 65535.0f;
}

static float smooth(float t) { return t * t * (3.0f - 2.0f * t); }

static float value_noise(float x, float y, float z)
{
    const int ix = static_cast<int>(std::floor(x)), iy = static_cast<int>(std::floor(y)), iz = static_cast<int>(std::floor(z));
    const float fx = smooth(x - ix), fy = smooth(y - iy), fz = smooth(z - iz);
    float c[8];
    for (int i = 0; i < 8; ++i) c[i] = hash(ix + (i & 1), iy + ((i >> 1) & 1), iz + ((i >> 2) & 1));
    const auto l = [](float a, float b, float t) { return a + (b - a) * t; };
    return l(l(l(c[0], c[1], fx), l(c[2], c[3], fx), fy), l(l(c[4], c[5], fx), l(c[6], c[7], fx), fy), fz);
}

int main(int, char** argv)
{
    using namespace nanovdb;
    tools::build::Grid<float> density(0.0f, "density");
    density.setTransform(0.125);
    auto a = density.getAccessor();
    for (int i = 0; i < 96; ++i)
        for (int j = 0; j < 64; ++j)
            for (int k = 0; k < 48; ++k)
            {
                const float x = (i - 48) / 48.0f, y = (j - 32) / 32.0f, z = (k - 16) / 24.0f;
                // Flat-bottomed: the lower part squashed.
                const float zz = z < 0.0f ? z * 2.5f : z;
                const float shape = 1.0f - std::sqrt(x * x + y * y + zz * zz);
                if (shape <= -0.3f) continue;
                float n = 0.0f, amp = 0.5f, f = 0.08f;
                for (int o = 0; o < 4; ++o) { n += amp * value_noise(i * f, j * f, k * f); amp *= 0.5f; f *= 2.0f; }
                const float d = shape + (n - 0.47f) * 0.8f;
                if (d <= 0.0f) continue;
                a.setValue(math::Coord(i, j, k), std::fmin(d * 3.0f, 1.0f));
            }
    auto h = tools::createNanoGrid(density);
    io::writeGrid(argv[1], h, io::Codec::NONE);
    return 0;
}
