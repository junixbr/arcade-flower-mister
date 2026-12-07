// SPDX-License-Identifier: GPL-2.0-or-later
module flower_pll (
    input  wire refclk,
    output wire clk_arcade,
    output wire locked
);

    altera_pll #(
        .reference_clock_frequency("50.0 MHz"),
        .fractional_vco_multiplier("true"),
        .pll_fractional_cout(32),
        .pll_dsm_out_sel("1st_order"),
        .operation_mode("direct"),
        .number_of_clocks(1),
        .output_clock_frequency0("73.728000 MHz"),
        .phase_shift0("0 ps"),
        .duty_cycle0(50),
        .pll_type("General"),
        .pll_subtype("General")
    ) altera_pll_i (
        .refclk(refclk),
        .rst(1'b0),
        .fbclk(1'b0),
        .fboutclk(),
        .outclk(clk_arcade),
        .locked(locked)
    );

endmodule
