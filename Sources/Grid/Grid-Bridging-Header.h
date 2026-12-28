// The two halves of Grid. Blood calls the functions of Host.swift, and Swift the ones of grid.h, which the
// build writes from `Blood/exports.blood`.
#include "grid.h"

// The same as in `Blood/host.blood`.

typedef struct { double width, height; } grid_Size;

typedef struct {
    grid_Size size;
    grid_Rect area;
    uint64_t displays;
    bool is_full_screen, reduces_motion, is_modal;
} grid_Screen;

typedef struct { uint32_t kind, window; grid_Size size; } grid_ShotRequest;

typedef struct {
    grid_Rect frame;
    uint32_t window;
    int32_t pid;
    uint32_t number;
    bool has_preview, is_dimmed;
} grid_Tile;

typedef struct { grid_Rect frame, tray; double footer; uint64_t selected; } grid_Panel;
