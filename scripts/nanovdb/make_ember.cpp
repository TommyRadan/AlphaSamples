// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

#include <nanovdb/tools/CreateNanoGrid.h>
#include <nanovdb/io/IO.h>
#include <cmath>
#include <vector>
// Writes content/volumes/ember.nvdb (also the engine's
// tests/fixtures/volumes/ball.nvdb): a grid "density" over voxels of
// [0, 24)^3 holding 1 - r / 10 within 10 voxels of voxel (12, 12, 12), and
// a grid "temperature" holding 1500 - 100 r (kelvin) within 5 of it, voxels
// of 0.25 m.
int main(int argc, char** argv)
{
    using namespace nanovdb;
    tools::build::Grid<float> density(0.0f, "density");
    tools::build::Grid<float> temperature(0.0f, "temperature");
    density.setTransform(0.25);
    temperature.setTransform(0.25);
    auto da = density.getAccessor();
    auto ta = temperature.getAccessor();
    for (int i = 0; i < 24; ++i)
        for (int j = 0; j < 24; ++j)
            for (int k = 0; k < 24; ++k)
            {
                const float r = std::sqrt(float((i - 12) * (i - 12) + (j - 12) * (j - 12) + (k - 12) * (k - 12)));
                if (r >= 10.0f) continue;
                da.setValue(math::Coord(i, j, k), 1.0f - r / 10.0f);
                if (r < 5.0f) ta.setValue(math::Coord(i, j, k), 1500.0f - 100.0f * r);
            }
    auto dh = tools::createNanoGrid(density);
    auto th = tools::createNanoGrid(temperature);
    std::vector<GridHandle<HostBuffer>> handles;
    handles.push_back(std::move(dh));
    handles.push_back(std::move(th));
    io::writeGrids(argv[1], handles, io::Codec::NONE);
    return 0;
}
