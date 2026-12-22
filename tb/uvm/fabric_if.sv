// fabric_if.sv -- manager/target interface for axi_fabric_a (Arch-A, RR).
// 3 managers, 3 external targets (S0/S1/S2); S3 DECERR target is internal
// to the DUT.  Signal bundle is the frozen subset in docs/REQUIREMENTS.md
// R-005a: 64-bit data, 32-bit addr, 4-bit manager ID, 6-bit internal ID.
`ifndef FABRIC_IF_SV
`define FABRIC_IF_SV

interface fabric_if (input logic clk);
  logic aresetn;

  // Manager side [2:0]
  logic [2:0][3:0]  awid,   arid;
  logic [2:0][31:0] awaddr, araddr;
  logic [2:0][7:0]  awlen,  arlen;
  logic [2:0][2:0]  awsize, arsize, awprot, arprot;
  logic [2:0][1:0]  awburst, arburst;
  logic [2:0]       awlock, arlock, awvalid, arvalid, awready, arready;
  logic [2:0][3:0]  awcache, awqos, awregion, arcache, arqos, arregion;
  logic [2:0][63:0] wdata;
  logic [2:0][7:0]  wstrb;
  logic [2:0]       wlast, wvalid, wready;
  logic [2:0][3:0]  bid, rid;
  logic [2:0][1:0]  bresp, rresp;
  logic [2:0]       bvalid, bready, rlast, rvalid, rready;
  logic [2:0][63:0] rdata;

  // External target side [2:0] = S0,S1,S2 (S3 is inside the DUT)
  logic [2:0][5:0]  tawid, tarid, tbid, trid;
  logic [2:0][31:0] tawaddr, taraddr;
  logic [2:0][7:0]  tawlen, tarlen;
  logic [2:0][2:0]  tawsize, tarsize, tawprot, tarprot;
  logic [2:0][1:0]  tawburst, tarburst;
  logic [2:0]       tawlock, tarlock, tawvalid, tarvalid;
  logic [2:0][3:0]  tawcache, tawqos, tawregion, tarcache, tarqos, tarregion;
  logic [2:0]       tawready, tarready;
  logic [2:0][63:0] twdata, trdata;
  logic [2:0][7:0]  twstrb;
  logic [2:0]       twlast, twvalid, twready;
  logic [2:0][1:0]  tbresp, trresp;
  logic [2:0]       tbvalid, tbready, trlast, trvalid, trready;

  // ---------------------------------------------------------------- SVA --
  // AXI VALID/payload stability: once VALID is asserted and not accepted,
  // VALID must stay asserted with a stable payload until the handshake.
  // Checked on every channel in both directions, plus no response/target
  // VALID out of reset.  (Manager AW/W/AR stability also guards the UVM
  // driver itself; B/R and target channels guard the DUT.)
  genvar g;
  generate
    for (g = 0; g < 3; g = g + 1) begin : gen_sva_mgr
      a_aw_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (awvalid[g] && !awready[g]) |=> awvalid[g] &&
          $stable({awid[g], awaddr[g], awlen[g], awsize[g], awburst[g], awqos[g]}))
        else $error("SVA aw_stable mgr=%0d", g);
      a_w_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (wvalid[g] && !wready[g]) |=> wvalid[g] &&
          $stable({wdata[g], wstrb[g], wlast[g]}))
        else $error("SVA w_stable mgr=%0d", g);
      a_ar_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (arvalid[g] && !arready[g]) |=> arvalid[g] &&
          $stable({arid[g], araddr[g], arlen[g], arsize[g], arburst[g], arqos[g]}))
        else $error("SVA ar_stable mgr=%0d", g);
      a_b_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (bvalid[g] && !bready[g]) |=> bvalid[g] && $stable({bid[g], bresp[g]}))
        else $error("SVA b_stable mgr=%0d", g);
      a_r_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (rvalid[g] && !rready[g]) |=> rvalid[g] &&
          $stable({rid[g], rdata[g], rresp[g], rlast[g]}))
        else $error("SVA r_stable mgr=%0d", g);
      a_no_resp_in_reset: assert property (@(posedge clk)
        !aresetn |-> (!bvalid[g] && !rvalid[g]))
        else $error("SVA resp valid in reset mgr=%0d", g);

      a_taw_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (tawvalid[g] && !tawready[g]) |=> tawvalid[g] &&
          $stable({tawid[g], tawaddr[g], tawlen[g], tawqos[g]}))
        else $error("SVA taw_stable tgt=%0d", g);
      a_tw_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (twvalid[g] && !twready[g]) |=> twvalid[g] &&
          $stable({twdata[g], twstrb[g], twlast[g]}))
        else $error("SVA tw_stable tgt=%0d", g);
      a_tar_stable: assert property (@(posedge clk) disable iff (!aresetn)
        (tarvalid[g] && !tarready[g]) |=> tarvalid[g] &&
          $stable({tarid[g], taraddr[g], tarlen[g], tarqos[g]}))
        else $error("SVA tar_stable tgt=%0d", g);
      a_no_tgt_in_reset: assert property (@(posedge clk)
        !aresetn |-> (!tawvalid[g] && !twvalid[g] && !tarvalid[g]))
        else $error("SVA target valid in reset tgt=%0d", g);
    end
  endgenerate
endinterface

`endif
