// SPDX-License-Identifier: GPL-2.0-or-later
module pll (
    input  wire refclk,
    output wire outclk_0,
    output wire locked
);

    flower_pll pll_inst (
        .refclk(refclk),
        .clk_arcade(outclk_0),
        .locked(locked)
    );

endmodule
