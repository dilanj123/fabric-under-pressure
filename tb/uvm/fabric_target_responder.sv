// fabric_target_responder.sv -- behavioural external target (S0/S1/S2).
//
// One write burst and one read burst at a time per target (queue depth 1;
// the cocotb endpoint model uses depth 8 -- see COVERAGE_EXCLUSIONS.md).
// Byte memory with WSTRB enables; initial contents are the deterministic
// pattern shared with tb/model/axi_endpoint_model.py:
//   byte(offset) = (offset*37 + salt*53 + 0x19) & 0xFF, salt=(target+1)*0x10
// The scoreboard re-derives the same pattern independently to predict RDATA.
// READY/VALID stalls come from a seeded LFSR so runs replay exactly.
`ifndef FABRIC_TARGET_RESPONDER_SV
`define FABRIC_TARGET_RESPONDER_SV

module fabric_target_responder #(
  parameter int TARGET = 0,
  parameter bit STALL  = 1'b1
) (
  input  logic        clk,
  input  logic        aresetn,
  input  logic [31:0] seed,
  // AW
  input  logic [5:0]  awid,
  input  logic [31:0] awaddr,
  input  logic [7:0]  awlen,
  input  logic        awvalid,
  output logic        awready,
  // W
  input  logic [63:0] wdata,
  input  logic [7:0]  wstrb,
  input  logic        wlast,
  input  logic        wvalid,
  output logic        wready,
  // B
  output logic [5:0]  bid,
  output logic [1:0]  bresp,
  output logic        bvalid,
  input  logic        bready,
  // AR
  input  logic [5:0]  arid,
  input  logic [31:0] araddr,
  input  logic [7:0]  arlen,
  input  logic        arvalid,
  output logic        arready,
  // R
  output logic [5:0]  rid,
  output logic [63:0] rdata,
  output logic [1:0]  rresp,
  output logic        rlast,
  output logic        rvalid,
  input  logic        rready
);
  localparam int MEM_BYTES = 65536;
  logic [7:0] mem [0:MEM_BYTES-1];

  function automatic logic [7:0] init_byte(input int offset);
    int salt;
    salt = (TARGET + 1) * 16;
    return 8'((offset * 37 + salt * 53 + 25) & 255);
  endfunction

  initial begin
    for (int i = 0; i < MEM_BYTES; i++) mem[i] = init_byte(i);
  end

  logic [15:0] lfsr;
  logic        wr_active, bvalid_q, rd_active;
  logic [5:0]  wr_id, rd_id, bid_q;
  logic [31:0] wr_addr, rd_addr;
  logic [4:0]  wr_beats_left, rd_beat, rd_beats;
  logic [1:0]  b_delay;

  wire stall_aw = STALL && (lfsr[1:0] == 2'b00);
  wire stall_w  = STALL && (lfsr[3:2] == 2'b00);
  wire stall_ar = STALL && (lfsr[5:4] == 2'b00);
  wire gap_r    = STALL && (lfsr[7:6] == 2'b00);

  assign awready = aresetn && !wr_active && !bvalid_q && !stall_aw;
  assign wready  = aresetn && wr_active && !stall_w;
  assign arready = aresetn && !rd_active && !stall_ar;
  assign bvalid  = bvalid_q && (b_delay == 2'd0);
  assign bid     = bid_q;
  assign bresp   = 2'b00;  // OKAY; SLVERR generation is excluded (see doc)
  assign rvalid  = aresetn && rd_active && !gap_r;
  assign rid     = rd_id;
  assign rresp   = 2'b00;
  assign rlast   = rd_active && (rd_beat == rd_beats - 5'd1);

  always_comb begin
    rdata = '0;
    for (int i = 0; i < 8; i++)
      rdata[i*8 +: 8] = mem[({16'b0, rd_addr[15:0]} + {11'b0, rd_beat, 3'b0} + i) & 65535];
  end

  always_ff @(posedge clk or negedge aresetn) begin
    if (!aresetn) begin
      lfsr <= 16'hACE1 ^ seed[15:0] ^ (TARGET * 16'h9E37);
      wr_active <= 1'b0; bvalid_q <= 1'b0; rd_active <= 1'b0;
      wr_id <= '0; rd_id <= '0; bid_q <= '0;
      wr_addr <= '0; rd_addr <= '0;
      wr_beats_left <= '0; rd_beat <= '0; rd_beats <= '0; b_delay <= '0;
    end else begin
      lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
      if (bvalid_q && b_delay != 2'd0) b_delay <= b_delay - 2'd1;

      if (awvalid && awready) begin
        wr_active     <= 1'b1;
        wr_id         <= awid;
        wr_addr       <= awaddr;
        wr_beats_left <= {1'b0, awlen[3:0]} + 5'd1;
      end else if (wvalid && wready) begin
        for (int i = 0; i < 8; i++)
          if (wstrb[i])
            mem[({16'b0, wr_addr[15:0]} + i) & 65535] <= wdata[i*8 +: 8];
        wr_addr <= wr_addr + 32'd8;
        if (wlast) begin
          wr_active <= 1'b0;
          bvalid_q  <= 1'b1;
          bid_q     <= wr_id;
          b_delay   <= STALL ? {1'b0, lfsr[8]} : 2'd0;
        end else begin
          wr_beats_left <= wr_beats_left - 5'd1;
        end
      end
      if (bvalid && bready) bvalid_q <= 1'b0;

      if (arvalid && arready) begin
        rd_active <= 1'b1;
        rd_id     <= arid;
        rd_addr   <= araddr;
        rd_beat   <= '0;
        rd_beats  <= {1'b0, arlen[3:0]} + 5'd1;
      end else if (rvalid && rready) begin
        if (rlast) rd_active <= 1'b0;
        else       rd_beat   <= rd_beat + 5'd1;
      end
    end
  end
endmodule

`endif
