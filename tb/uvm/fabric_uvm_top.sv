// fabric_uvm_top.sv -- DUT + target responders + UVM run_test.
`include "uvm_macros.svh"
import uvm_pkg::*;
import fabric_uvm_pkg::*;

module fabric_uvm_top;
  logic clk = 0;
  always #5 clk = ~clk;

  fabric_if vif (clk);
  logic [31:0] seed = 32'd1;

  axi_fabric_a dut (
    .ACLK(clk), .ARESETn(vif.aresetn),
    .manager_awid(vif.awid), .manager_awaddr(vif.awaddr),
    .manager_awlen(vif.awlen), .manager_awsize(vif.awsize),
    .manager_awburst(vif.awburst), .manager_awlock(vif.awlock),
    .manager_awcache(vif.awcache), .manager_awprot(vif.awprot),
    .manager_awqos(vif.awqos), .manager_awregion(vif.awregion),
    .manager_awvalid(vif.awvalid), .manager_awready(vif.awready),
    .manager_wdata(vif.wdata), .manager_wstrb(vif.wstrb),
    .manager_wlast(vif.wlast), .manager_wvalid(vif.wvalid),
    .manager_wready(vif.wready),
    .manager_bid(vif.bid), .manager_bresp(vif.bresp),
    .manager_bvalid(vif.bvalid), .manager_bready(vif.bready),
    .manager_arid(vif.arid), .manager_araddr(vif.araddr),
    .manager_arlen(vif.arlen), .manager_arsize(vif.arsize),
    .manager_arburst(vif.arburst), .manager_arlock(vif.arlock),
    .manager_arcache(vif.arcache), .manager_arprot(vif.arprot),
    .manager_arqos(vif.arqos), .manager_arregion(vif.arregion),
    .manager_arvalid(vif.arvalid), .manager_arready(vif.arready),
    .manager_rid(vif.rid), .manager_rdata(vif.rdata),
    .manager_rresp(vif.rresp), .manager_rlast(vif.rlast),
    .manager_rvalid(vif.rvalid), .manager_rready(vif.rready),
    .target_awid(vif.tawid), .target_awaddr(vif.tawaddr),
    .target_awlen(vif.tawlen), .target_awsize(vif.tawsize),
    .target_awburst(vif.tawburst), .target_awlock(vif.tawlock),
    .target_awcache(vif.tawcache), .target_awprot(vif.tawprot),
    .target_awqos(vif.tawqos), .target_awregion(vif.tawregion),
    .target_awvalid(vif.tawvalid), .target_awready(vif.tawready),
    .target_wdata(vif.twdata), .target_wstrb(vif.twstrb),
    .target_wlast(vif.twlast), .target_wvalid(vif.twvalid),
    .target_wready(vif.twready),
    .target_bid(vif.tbid), .target_bresp(vif.tbresp),
    .target_bvalid(vif.tbvalid), .target_bready(vif.tbready),
    .target_arid(vif.tarid), .target_araddr(vif.taraddr),
    .target_arlen(vif.tarlen), .target_arsize(vif.tarsize),
    .target_arburst(vif.tarburst), .target_arlock(vif.tarlock),
    .target_arcache(vif.tarcache), .target_arprot(vif.tarprot),
    .target_arqos(vif.tarqos), .target_arregion(vif.tarregion),
    .target_arvalid(vif.tarvalid), .target_arready(vif.tarready),
    .target_rid(vif.trid), .target_rdata(vif.trdata),
    .target_rresp(vif.trresp), .target_rlast(vif.trlast),
    .target_rvalid(vif.trvalid), .target_rready(vif.trready)
  );

  genvar g;
  generate
    for (g = 0; g < 3; g = g + 1) begin : gen_target
      fabric_target_responder #(.TARGET(g)) u_resp (
        .clk(clk), .aresetn(vif.aresetn), .seed(seed),
        .awid(vif.tawid[g]), .awaddr(vif.tawaddr[g]), .awlen(vif.tawlen[g]),
        .awvalid(vif.tawvalid[g]), .awready(vif.tawready[g]),
        .wdata(vif.twdata[g]), .wstrb(vif.twstrb[g]), .wlast(vif.twlast[g]),
        .wvalid(vif.twvalid[g]), .wready(vif.twready[g]),
        .bid(vif.tbid[g]), .bresp(vif.tbresp[g]),
        .bvalid(vif.tbvalid[g]), .bready(vif.tbready[g]),
        .arid(vif.tarid[g]), .araddr(vif.taraddr[g]), .arlen(vif.tarlen[g]),
        .arvalid(vif.tarvalid[g]), .arready(vif.tarready[g]),
        .rid(vif.trid[g]), .rdata(vif.trdata[g]), .rresp(vif.trresp[g]),
        .rlast(vif.trlast[g]), .rvalid(vif.trvalid[g]), .rready(vif.trready[g])
      );
    end
  endgenerate

  initial begin
    vif.aresetn = 1'b1;
    void'($value$plusargs("SEED=%d", seed));
    #2 vif.aresetn = 1'b0;
    repeat (5) @(posedge clk);
    @(negedge clk) vif.aresetn = 1'b1;
  end

  initial begin
    uvm_config_db#(virtual fabric_if)::set(null, "*", "vif", vif);
    run_test();
  end

  initial begin
    #20000000;
    $fatal(1, "fabric_uvm_top watchdog timeout");
  end
endmodule
