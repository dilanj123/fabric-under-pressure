// fabric_uvm_pkg.sv -- UVM environment for axi_fabric_a (Architecture A).
//
// Scope: all 3 managers driven concurrently (one agent each), S0/S1/S2
// external behavioural targets, internal S3 DECERR target exercised via
// unmapped addresses.  The scoreboard is an independent expectation model:
// it decodes addresses itself, predicts target routing / internal IDs /
// W-beat delivery / BRESP / RRESP / RDATA (byte-memory model) from
// manager-side handshakes only, and checks target-side and response
// handshakes against that prediction.  It never reads DUT internals.
//
// Constrained-random: item.randomize() with constraints (qualified on
// on Verilator 5.055 + Accellera UVM 1800.2-2020.3.1, UVM_NO_DPI).  Each item
// is srandom()-seeded from +SEED so a run replays exactly; driver/target
// stalls use seeded LFSRs for the same reason.
`ifndef FABRIC_UVM_PKG_SV
`define FABRIC_UVM_PKG_SV
`include "uvm_macros.svh"

package fabric_uvm_pkg;
  import uvm_pkg::*;

  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_DECERR = 2'b11;

  // Address map (docs/REQUIREMENTS.md R-004), re-derived here for the
  // scoreboard/coverage so expectation does not import RTL constants.
  function automatic int decode_target(input logic [31:0] addr);
    if (addr <= 32'h0000_FFFF) return 0;
    if (addr >= 32'h1000_0000 && addr <= 32'h1000_FFFF) return 1;
    if (addr >= 32'h2000_0000 && addr <= 32'h2000_0FFF) return 2;
    return 3;
  endfunction

  function automatic logic [31:0] target_base(input int target);
    case (target)
      0: return 32'h0000_0000;
      1: return 32'h1000_0000;
      2: return 32'h2000_0000;
      default: return 32'h3000_0000;  // unmapped -> S3 DECERR
    endcase
  endfunction

  // ---------------------------------------------------------- transaction
  class fabric_item extends uvm_sequence_item;
    int mgr;       // set by sequence before randomize
    int seq_idx;   // set by sequence before randomize (address slot / data tag)
    bit split_dir_addr;  // random/contention: reads use a disjoint slot
                         // region from writes (no same-address W/R race);
                         // directed RAW leaves this 0
    bit [3:0] id;  // set by sequence (rotating; fabric blocks live-ID reuse)

    rand bit        is_write;
    rand int        target;    // 0..3 (3 = S3 DECERR)
    rand int        beats;     // 1..16
    rand bit [3:0]  qos;
    rand int        delay;     // idle cycles before driving
    rand bit        partial_strb;
    rand bit [7:0]  strb_pat;
    rand bit [23:0] data_seed;

    logic [31:0] addr;
    logic [63:0] data [16];
    logic [7:0]  strb [16];

    constraint c_target { target dist {0 := 3, 1 := 3, 2 := 2, 3 := 1}; }
    constraint c_beats  { beats dist {1 := 3, [2:4] := 4, [5:8] := 2, [9:16] := 1}; }
    constraint c_delay  { delay inside {[0:3]}; }
    constraint c_strb   { strb_pat != 8'h00; partial_strb dist {0 := 4, 1 := 1}; }

    `uvm_object_utils_begin(fabric_item)
      `uvm_field_int(mgr, UVM_ALL_ON)
      `uvm_field_int(is_write, UVM_ALL_ON)
      `uvm_field_int(target, UVM_ALL_ON)
      `uvm_field_int(beats, UVM_ALL_ON)
      `uvm_field_int(addr, UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "fabric_item"); super.new(name); endfunction

    // Address/data construction shared by random (post_randomize) and
    // directed (explicit fields + finalize) items.  Slots are disjoint per
    // manager so concurrent random traffic does not race on one address;
    // read-after-write is tested in a drained directed phase.
    function void finalize();
      int slot;
      slot = (target == 2) ? (seq_idx % 4) : (seq_idx % 16);
      // Manager stride must exceed slot span (16*128=0x800; S2: 4*128),
      // doubled when read/write slot regions are split, or managers'
      // slots overlap and random RDATA races another writer.
      if (target == 2)
        addr = target_base(target) + (mgr * 32'h400) + (slot * 128)
             + ((split_dir_addr && !is_write) ? 32'h200 : 32'h0);
      else
        addr = target_base(target) + (mgr * 32'h1000) + (slot * 128)
             + ((split_dir_addr && !is_write) ? 32'h800 : 32'h0);
      for (int b = 0; b < 16; b++) begin
        data[b] = {8'hA5, mgr[7:0], seq_idx[15:0], b[7:0], data_seed};
        strb[b] = partial_strb ? strb_pat : 8'hFF;
      end
    endfunction

    function void post_randomize(); finalize(); endfunction

    // Seeded pseudo-random fallback if the simulator's constrained
    // randomize() rejects the constraint set (observed: inline
    // randomize() with {} dist fails on Verilator 5.055).  Deterministic
    // xorshift32; same field distributions as the constraints above.
    function void fallback_assign(int seed_i);
      bit [31:0] x = 32'(seed_i) ^ 32'h9E3779B9;
      int r;
      // xorshift32 step macro via repeated inline steps
      x ^= x << 13; x ^= x >> 17; x ^= x << 5; r = x % 9;
      target = (r < 3) ? 0 : (r < 6) ? 1 : (r < 8) ? 2 : 3;
      x ^= x << 13; x ^= x >> 17; x ^= x << 5; is_write = x[0];
      x ^= x << 13; x ^= x >> 17; x ^= x << 5; r = x % 10;
      beats = (r < 3) ? 1 : (r < 7) ? 2 + (x >> 4) % 3
            : (r < 9) ? 5 + (x >> 4) % 4 : 9 + (x >> 4) % 8;
      x ^= x << 13; x ^= x >> 17; x ^= x << 5;
      qos = x[3:0]; delay = (x >> 4) % 4;
      partial_strb = ((x >> 6) % 5 == 0);
      strb_pat = x[15:8] | 8'h01;
      data_seed = x[23:0];
      finalize();
    endfunction

    function string convert2string();
      return $sformatf("mgr=%0d %s id=%0d tgt=S%0d addr=%08x beats=%0d qos=%0d",
                       mgr, is_write ? "WR" : "RD", id, target, addr, beats, qos);
    endfunction
  endclass

  // ------------------------------------------------------------- event
  typedef enum int {EV_AW, EV_AR, EV_W, EV_B, EV_R, EV_TAW, EV_TAR, EV_TW} ev_kind_e;

  class fabric_event extends uvm_sequence_item;
    ev_kind_e    kind;
    int          mgr;         // manager (for target events: decoded later)
    int          target;      // external target index for EV_T*, else -1
    bit [3:0]    id;
    bit [5:0]    internal_id;
    logic [31:0] addr;
    int          beats;
    bit [3:0]    qos;
    logic [63:0] data;
    logic [7:0]  strb;
    bit          last;
    logic [1:0]  resp;
    `uvm_object_utils(fabric_event)
    function new(string name = "fabric_event"); super.new(name); endfunction
  endclass

  // ---------------------------------------------------------- sequences
  class fabric_base_seq extends uvm_sequence #(fabric_item);
    int mgr = 0;
    int seed = 1;
    int n = 36;
    int fixed_target = -1;
    function new(string name = "fabric_base_seq"); super.new(name); endfunction

    task send_item(fabric_item it);
      start_item(it);
      finish_item(it);
    endtask

    task send_directed(bit is_write, int target, int beats, int slot, int id, bit split = 0);
      fabric_item it = fabric_item::type_id::create("dir_it");
      it.mgr = mgr; it.seq_idx = slot; it.id = id[3:0]; it.split_dir_addr = split;
      it.is_write = is_write; it.target = target; it.beats = beats;
      it.qos = 4'(mgr); it.delay = 0; it.partial_strb = 0;
      it.data_seed = 24'(seed + slot * 131 + mgr * 17);
      it.finalize();
      send_item(it);
    endtask
  endclass

  class fabric_random_seq extends fabric_base_seq;
    `uvm_object_utils(fabric_random_seq)
    function new(string name = "fabric_random_seq"); super.new(name); endfunction
    task body();
      for (int i = 0; i < n; i++) begin
        fabric_item it = fabric_item::type_id::create("rand_it");
        it.mgr = mgr; it.seq_idx = i; it.id = 4'(i % 8); it.split_dir_addr = 1;
        it.srandom(seed + mgr * 100003 + i * 7919);
        start_item(it);
        if (fixed_target >= 0) begin
          it.target = fixed_target;
          it.target.rand_mode(0);
        end
        if (!it.randomize()) begin
          if (i == 0)
            `uvm_info("SEQ_FALLBACK",
              "constrained randomize() rejected; using seeded pseudo-random fallback",
              UVM_LOW)
          it.fallback_assign(seed + mgr * 100003 + i * 7919);
          if (fixed_target >= 0) begin it.target = fixed_target; it.finalize(); end
        end
        `uvm_info("SEQ", it.convert2string(), UVM_HIGH)
        finish_item(it);
      end
    endtask
  endclass

  // Directed coverage of every target in both directions, len extremes.
  // phase 0: mixed W/R to S0..S3.  phase 1: write slot 10 on S0 (RAW setup,
  // drained by test).  phase 2: read slot 10 back.
  class fabric_directed_seq extends fabric_base_seq;
    `uvm_object_utils(fabric_directed_seq)
    int phase = 0;
    function new(string name = "fabric_directed_seq"); super.new(name); endfunction
    task body();
      if (phase == 0) begin
        send_directed(1, 0, 1,  0, 0);
        send_directed(0, 1, 16, 1, 1);
        send_directed(1, 2, 4,  2, 2);
        send_directed(0, 3, 2,  3, 3);
        send_directed(1, 3, 16, 4, 4);
        send_directed(0, 2, 1,  5, 5);
        send_directed(1, 1, 8,  6, 6);
        send_directed(0, 0, 4,  7, 7);
      end else if (phase == 1) begin
        send_directed(1, 0, 4, 10, 5);
      end else begin
        send_directed(0, 0, 4, 10, 6);
      end
    endtask
  endclass

  // All managers hammer one target: RR arbitration + backpressure.
  class fabric_contention_seq extends fabric_base_seq;
    `uvm_object_utils(fabric_contention_seq)
    function new(string name = "fabric_contention_seq"); super.new(name); endfunction
    task body();
      int lens [5] = '{1, 4, 8, 16, 2};
      for (int i = 0; i < n; i++)
        send_directed(i[0], 0, lens[i % 5], i, i % 8, 1);
    endtask
  endclass

  // One manager, four targets at once: outstanding tracking (reads admit
  // to four target slots concurrently; writes accumulate behind B stalls).
  class fabric_outstanding_seq extends fabric_base_seq;
    `uvm_object_utils(fabric_outstanding_seq)
    int phase = 0;
    function new(string name = "fabric_outstanding_seq"); super.new(name); endfunction
    task body();
      for (int t = 0; t < 4; t++)
        send_directed(phase[0], t, 16, t, t);
    endtask
  endclass

  // Virtual sequence: same per-manager sequence on all three sequencers.
  class fabric_vseq extends uvm_sequence;
    `uvm_object_utils(fabric_vseq)
    uvm_sequencer #(fabric_item) sqr [3];
    string mode = "random";   // random | directed | contention | outstanding
    int seed = 1;
    int n = 36;
    int phase = 0;
    function new(string name = "fabric_vseq"); super.new(name); endfunction
    task body();
      fork
        begin : m0 run_one(0); end
        begin : m1 run_one(1); end
        begin : m2 run_one(2); end
      join
    endtask
    task run_one(int m);
      fabric_base_seq s;
      case (mode)
        "directed": begin
          fabric_directed_seq d = fabric_directed_seq::type_id::create("dseq");
          d.phase = phase; s = d;
        end
        "contention": s = fabric_contention_seq::type_id::create("cseq");
        "outstanding": begin
          fabric_outstanding_seq o = fabric_outstanding_seq::type_id::create("oseq");
          o.phase = phase; s = o;
        end
        default: s = fabric_random_seq::type_id::create("rseq");
      endcase
      s.mgr = m; s.seed = seed; s.n = n;
      s.start(sqr[m]);
    endtask
  endclass

  // ------------------------------------------------------------- driver
  // One driver per manager.  Write/read channel engines run concurrently
  // and do not wait for B/R, so reads/writes can be outstanding (fabric
  // admits up to 4/dir/manager); each engine serialises its own channel
  // (single W owner per manager).
  // BREADY/RREADY are toggled by a seeded LFSR to create response
  // backpressure.  Signals are driven/sampled around negedge so posedge
  // handshakes are race-free: VALID/READY seen at negedge+1ns are the
  // values the DUT samples at the next posedge.
  class fabric_driver extends uvm_driver #(fabric_item);
    `uvm_component_utils(fabric_driver)
    virtual fabric_if vif;
    int mgr = 0;
    int seed = 1;
    logic [15:0] lfsr;
    // Per-direction FIFO channel engines (deterministic order; avoids
    // fork-capture/semaphore dependence).  Engines do not wait for B/R,
    // so transactions remain outstanding in the fabric.
    fabric_item wr_q [$];
    fabric_item rd_q [$];
    event wr_ev, rd_ev;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual fabric_if)::get(this, "", "vif", vif))
        `uvm_fatal("DRV", "no vif in config_db")
      void'(uvm_config_db#(int)::get(this, "", "mgr", mgr));
      void'($value$plusargs("SEED=%d", seed));
      lfsr = 16'hACE1 ^ seed[15:0] ^ (mgr * 16'h1F3D);
    endfunction

    task run_phase(uvm_phase phase);
      vif.awvalid[mgr] <= 0; vif.wvalid[mgr] <= 0; vif.arvalid[mgr] <= 0;
      vif.bready[mgr] <= 1;  vif.rready[mgr] <= 1;
      vif.awsize[mgr] <= 3;  vif.arsize[mgr] <= 3;
      vif.awburst[mgr] <= 2'b01; vif.arburst[mgr] <= 2'b01;
      vif.awlock[mgr] <= 0;  vif.arlock[mgr] <= 0;
      vif.awcache[mgr] <= 0; vif.arcache[mgr] <= 0;
      vif.awprot[mgr] <= 0;  vif.arprot[mgr] <= 0;
      vif.awregion[mgr] <= 0; vif.arregion[mgr] <= 0;
      wait (vif.aresetn === 1'b1);
      fork
        ready_toggler();
        wr_engine();
        rd_engine();
        forever begin
          fabric_item it;
          seq_item_port.get_next_item(it);
          if (it.is_write) begin wr_q.push_back(it); ->wr_ev; end
          else             begin rd_q.push_back(it); ->rd_ev; end
          seq_item_port.item_done();
        end
      join_none
    endtask

    task wr_engine();
      forever begin
        fabric_item it;
        while (wr_q.size() == 0) @(wr_ev);
        it = wr_q.pop_front();
        drive_write(it);
      end
    endtask

    task rd_engine();
      forever begin
        fabric_item it;
        while (rd_q.size() == 0) @(rd_ev);
        it = rd_q.pop_front();
        drive_read(it);
      end
    endtask

    task ready_toggler();
      forever begin
        @(posedge vif.clk);
        lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        vif.bready[mgr] <= lfsr[2] | lfsr[0];   // ~75% ready
        vif.rready[mgr] <= lfsr[3] | lfsr[1];
      end
    endtask

    task drive_write(fabric_item it);
      bit aw_done; int w_idx; bit aw_fire, w_fire;
      repeat (it.delay) @(posedge vif.clk);
      @(negedge vif.clk);
      vif.awid[mgr]    <= it.id;
      vif.awaddr[mgr]  <= it.addr;
      vif.awlen[mgr]   <= 8'(it.beats - 1);
      vif.awqos[mgr]   <= it.qos;
      vif.awvalid[mgr] <= 1'b1;
      vif.wdata[mgr]   <= it.data[0];
      vif.wstrb[mgr]   <= it.strb[0];
      vif.wlast[mgr]   <= (it.beats == 1);
      vif.wvalid[mgr]  <= 1'b1;
      aw_done = 0; w_idx = 0;
      while (!aw_done || w_idx < it.beats) begin
        #1;  // sample this cycle: handshake lands on the next posedge
        aw_fire = vif.awvalid[mgr] && vif.awready[mgr];
        w_fire  = vif.wvalid[mgr]  && vif.wready[mgr];
        @(posedge vif.clk);
        @(negedge vif.clk);
        if (aw_fire) begin vif.awvalid[mgr] <= 1'b0; aw_done = 1; end
        if (w_fire) begin
          w_idx++;
          if (w_idx >= it.beats) vif.wvalid[mgr] <= 1'b0;
          else begin
            vif.wdata[mgr] <= it.data[w_idx];
            vif.wstrb[mgr] <= it.strb[w_idx];
            vif.wlast[mgr] <= (w_idx == it.beats - 1);
          end
        end
      end
    endtask

    task drive_read(fabric_item it);
      bit ar_fire;
      repeat (it.delay) @(posedge vif.clk);
      @(negedge vif.clk);
      vif.arid[mgr]    <= it.id;
      vif.araddr[mgr]  <= it.addr;
      vif.arlen[mgr]   <= 8'(it.beats - 1);
      vif.arqos[mgr]   <= it.qos;
      vif.arvalid[mgr] <= 1'b1;
      ar_fire = 0;
      while (!ar_fire) begin
        #1;  // sample this cycle: handshake lands on the next posedge
        ar_fire = vif.arvalid[mgr] && vif.arready[mgr];
        @(posedge vif.clk);
        @(negedge vif.clk);
        if (ar_fire) vif.arvalid[mgr] <= 1'b0;
      end
    endtask
  endclass

  // ------------------------------------------------------------ monitor
  // Per-manager passive monitor: publishes every manager-side handshake.
  class fabric_monitor extends uvm_monitor;
    `uvm_component_utils(fabric_monitor)
    virtual fabric_if vif;
    int mgr = 0;
    uvm_analysis_port #(fabric_event) ap;
    function new(string name, uvm_component parent);
      super.new(name, parent); ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual fabric_if)::get(this, "", "vif", vif))
        `uvm_fatal("MON", "no vif in config_db")
      void'(uvm_config_db#(int)::get(this, "", "mgr", mgr));
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(negedge vif.clk); #1;
        if (vif.aresetn) begin
          if (vif.awvalid[mgr] && vif.awready[mgr]) begin
            fabric_event e = fabric_event::type_id::create("ev_aw");
            e.kind = EV_AW; e.mgr = mgr; e.target = -1;
            e.id = vif.awid[mgr]; e.addr = vif.awaddr[mgr];
            e.beats = vif.awlen[mgr] + 1; e.qos = vif.awqos[mgr];
            ap.write(e);
          end
          if (vif.arvalid[mgr] && vif.arready[mgr]) begin
            fabric_event e = fabric_event::type_id::create("ev_ar");
            e.kind = EV_AR; e.mgr = mgr; e.target = -1;
            e.id = vif.arid[mgr]; e.addr = vif.araddr[mgr];
            e.beats = vif.arlen[mgr] + 1; e.qos = vif.arqos[mgr];
            ap.write(e);
          end
          if (vif.wvalid[mgr] && vif.wready[mgr]) begin
            fabric_event e = fabric_event::type_id::create("ev_w");
            e.kind = EV_W; e.mgr = mgr; e.target = -1;
            e.data = vif.wdata[mgr]; e.strb = vif.wstrb[mgr];
            e.last = vif.wlast[mgr];
            ap.write(e);
          end
          if (vif.bvalid[mgr] && vif.bready[mgr]) begin
            fabric_event e = fabric_event::type_id::create("ev_b");
            e.kind = EV_B; e.mgr = mgr; e.target = -1;
            e.id = vif.bid[mgr]; e.resp = vif.bresp[mgr]; e.last = 1;
            ap.write(e);
          end
          if (vif.rvalid[mgr] && vif.rready[mgr]) begin
            fabric_event e = fabric_event::type_id::create("ev_r");
            e.kind = EV_R; e.mgr = mgr; e.target = -1;
            e.id = vif.rid[mgr]; e.data = vif.rdata[mgr];
            e.resp = vif.rresp[mgr]; e.last = vif.rlast[mgr];
            ap.write(e);
          end
        end
      end
    endtask
  endclass

  // Target-side monitor (S0/S1/S2): routing/ID/W-delivery observation.
  class fabric_target_monitor extends uvm_monitor;
    `uvm_component_utils(fabric_target_monitor)
    virtual fabric_if vif;
    uvm_analysis_port #(fabric_event) ap;
    function new(string name, uvm_component parent);
      super.new(name, parent); ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual fabric_if)::get(this, "", "vif", vif))
        `uvm_fatal("TMON", "no vif in config_db")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(negedge vif.clk); #1;
        if (vif.aresetn) begin
          for (int t = 0; t < 3; t++) begin
            if (vif.tawvalid[t] && vif.tawready[t]) begin
              fabric_event e = fabric_event::type_id::create("ev_taw");
              e.kind = EV_TAW; e.target = t; e.internal_id = vif.tawid[t];
              e.addr = vif.tawaddr[t]; e.beats = vif.tawlen[t] + 1;
              e.qos = vif.tawqos[t];
              ap.write(e);
            end
            if (vif.tarvalid[t] && vif.tarready[t]) begin
              fabric_event e = fabric_event::type_id::create("ev_tar");
              e.kind = EV_TAR; e.target = t; e.internal_id = vif.tarid[t];
              e.addr = vif.taraddr[t]; e.beats = vif.tarlen[t] + 1;
              e.qos = vif.tarqos[t];
              ap.write(e);
            end
            if (vif.twvalid[t] && vif.twready[t]) begin
              fabric_event e = fabric_event::type_id::create("ev_tw");
              e.kind = EV_TW; e.target = t;
              e.data = vif.twdata[t]; e.strb = vif.twstrb[t];
              e.last = vif.twlast[t];
              ap.write(e);
            end
          end
        end
      end
    endtask
  endclass

  class fabric_agent extends uvm_agent;
    `uvm_component_utils(fabric_agent)
    int mgr = 0;
    uvm_sequencer #(fabric_item) sqr;
    fabric_driver drv;
    fabric_monitor mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      void'(uvm_config_db#(int)::get(this, "", "mgr", mgr));
      uvm_config_db#(int)::set(this, "*", "mgr", mgr);
      sqr = uvm_sequencer#(fabric_item)::type_id::create("sqr", this);
      drv = fabric_driver::type_id::create("drv", this);
      mon = fabric_monitor::type_id::create("mon", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  // ---------------------------------------------------------- scoreboard
  class fabric_pending extends uvm_object;
    `uvm_object_utils(fabric_pending)
    int mgr, target, beats;
    bit [3:0] id;
    logic [31:0] addr;
    int mgr_w_count, tgt_w_count, r_count;
    bit tgt_addr_seen;
    logic [63:0] exp_w_data [16];
    logic [7:0]  exp_w_strb [16];
    logic [63:0] exp_r_data [16];
    function new(string name = "fabric_pending"); super.new(name); endfunction
  endclass

  `uvm_analysis_imp_decl(_mgr)
  `uvm_analysis_imp_decl(_tgt)

  class fabric_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(fabric_scoreboard)
    uvm_analysis_imp_mgr #(fabric_event, fabric_scoreboard) imp_mgr;
    uvm_analysis_imp_tgt #(fabric_event, fabric_scoreboard) imp_tgt;

    fabric_pending wr_pend [string];
    fabric_pending rd_pend [string];
    string w_owner_q [3][$];
    logic [7:0] mem [3][65536];

    int admitted_w, admitted_r, completed, checks, mismatches;
    int expected_total = -1;
    bit corrupt_expect;   // +CORRUPT_EXPECT=1: flip first expected BRESP
    bit corrupt_done;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      imp_mgr = new("imp_mgr", this);
      imp_tgt = new("imp_tgt", this);
      for (int t = 0; t < 3; t++)
        for (int i = 0; i < 65536; i++)
          mem[t][i] = 8'((i * 37 + ((t + 1) * 16) * 53 + 25) & 255);
    endfunction

    function void build_phase(uvm_phase phase);
      int c;
      super.build_phase(phase);
      if ($value$plusargs("CORRUPT_EXPECT=%d", c)) corrupt_expect = (c != 0);
    endfunction

    function string key(int mgr, bit [3:0] id);
      return $sformatf("%0d_%0d", mgr, id);
    endfunction

    function void mismatch(string msg);
      mismatches++;
      `uvm_error("SB_MISMATCH", msg)
    endfunction

    function logic [63:0] mem_read64(int target, logic [31:0] addr);
      logic [63:0] d;
      for (int i = 0; i < 8; i++)
        d[i*8 +: 8] = mem[target][(addr[15:0] + i) & 65535];
      return d;
    endfunction

    // ---- manager-side events: build expectation
    function void write_mgr(fabric_event e);
      case (e.kind)
        EV_AW: begin
          string k = key(e.mgr, e.id);
          fabric_pending p;
          if (wr_pend.exists(k))
            mismatch($sformatf("duplicate live write mgr=%0d id=%0d", e.mgr, e.id));
          p = fabric_pending::type_id::create("wr_pend");
          p.mgr = e.mgr; p.id = e.id; p.addr = e.addr; p.beats = e.beats;
          p.target = decode_target(e.addr);
          wr_pend[k] = p;
          w_owner_q[e.mgr].push_back(k);
          admitted_w++;
        end
        EV_AR: begin
          string k = key(e.mgr, e.id);
          fabric_pending p;
          if (rd_pend.exists(k))
            mismatch($sformatf("duplicate live read mgr=%0d id=%0d", e.mgr, e.id));
          p = fabric_pending::type_id::create("rd_pend");
          p.mgr = e.mgr; p.id = e.id; p.addr = e.addr; p.beats = e.beats;
          p.target = decode_target(e.addr);
          for (int b = 0; b < e.beats; b++)
            p.exp_r_data[b] = (p.target == 3) ? 64'h0
                              : mem_read64(p.target, e.addr + b * 8);
          rd_pend[k] = p;
          admitted_r++;
        end
        EV_W: begin
          fabric_pending p;
          if (w_owner_q[e.mgr].size() == 0) begin
            mismatch($sformatf("manager W with no admitted AW mgr=%0d", e.mgr));
          end else begin
            int beat;
            p = wr_pend[w_owner_q[e.mgr][0]];
            beat = p.mgr_w_count;
            checks++;
            if (beat >= p.beats)
              mismatch($sformatf("extra W beat mgr=%0d id=%0d", e.mgr, p.id));
            else begin
              if (e.last !== (beat == p.beats - 1))
                mismatch($sformatf("WLAST mgr=%0d id=%0d beat=%0d last=%b beats=%0d",
                                   e.mgr, p.id, beat, e.last, p.beats));
              p.exp_w_data[beat] = e.data;
              p.exp_w_strb[beat] = e.strb;
              if (p.target < 3)
                for (int i = 0; i < 8; i++)
                  if (e.strb[i])
                    mem[p.target][(p.addr[15:0] + beat * 8 + i) & 65535]
                      = e.data[i*8 +: 8];
              p.mgr_w_count++;
              if (e.last) void'(w_owner_q[e.mgr].pop_front());
            end
          end
        end
        EV_B: begin
          string k = key(e.mgr, e.id);
          checks++;
          if (!wr_pend.exists(k)) begin
            mismatch($sformatf("B with no live write mgr=%0d id=%0d", e.mgr, e.id));
          end else begin
            fabric_pending p = wr_pend[k];
            logic [1:0] exp_resp = (p.target == 3) ? RESP_DECERR : RESP_OKAY;
            if (corrupt_expect && !corrupt_done) begin
              corrupt_done = 1;
              exp_resp = ~exp_resp;
              `uvm_info("SB_CORRUPT", "CORRUPT_EXPECT: flipping first expected BRESP", UVM_LOW)
            end
            if (e.resp !== exp_resp)
              mismatch($sformatf("BRESP mgr=%0d id=%0d tgt=S%0d exp=%b act=%b",
                                 e.mgr, e.id, p.target, exp_resp, e.resp));
            if (p.mgr_w_count != p.beats)
              mismatch($sformatf("premature B mgr=%0d id=%0d w_beats=%0d/%0d",
                                 e.mgr, e.id, p.mgr_w_count, p.beats));
            if (p.target < 3 && (!p.tgt_addr_seen || p.tgt_w_count != p.beats))
              mismatch($sformatf("B before target delivery mgr=%0d id=%0d tgt=S%0d aw_seen=%b tw=%0d/%0d",
                                 e.mgr, e.id, p.target, p.tgt_addr_seen,
                                 p.tgt_w_count, p.beats));
            wr_pend.delete(k);
            completed++;
          end
        end
        EV_R: begin
          string k = key(e.mgr, e.id);
          checks++;
          if (!rd_pend.exists(k)) begin
            mismatch($sformatf("R with no live read mgr=%0d id=%0d", e.mgr, e.id));
          end else begin
            fabric_pending p = rd_pend[k];
            int beat = p.r_count;
            logic [1:0] exp_resp = (p.target == 3) ? RESP_DECERR : RESP_OKAY;
            if (beat >= p.beats) begin
              mismatch($sformatf("extra R beat mgr=%0d id=%0d", e.mgr, e.id));
            end else begin
              if (e.resp !== exp_resp)
                mismatch($sformatf("RRESP mgr=%0d id=%0d tgt=S%0d beat=%0d exp=%b act=%b",
                                   e.mgr, e.id, p.target, beat, exp_resp, e.resp));
              if (e.data !== p.exp_r_data[beat])
                mismatch($sformatf("RDATA mgr=%0d id=%0d tgt=S%0d beat=%0d exp=%016x act=%016x",
                                   e.mgr, e.id, p.target, beat,
                                   p.exp_r_data[beat], e.data));
              if (e.last !== (beat == p.beats - 1))
                mismatch($sformatf("RLAST mgr=%0d id=%0d beat=%0d last=%b beats=%0d",
                                   e.mgr, e.id, beat, e.last, p.beats));
              p.r_count++;
              if (e.last) begin rd_pend.delete(k); completed++; end
            end
          end
        end
        default: ;
      endcase
    endfunction

    // ---- target-side events: check routing / internal ID / W delivery
    function void write_tgt(fabric_event e);
      case (e.kind)
        EV_TAW, EV_TAR: begin
          int mgr = e.internal_id[5:4];
          bit [3:0] id = e.internal_id[3:0];
          string k;
          checks++;
          if (mgr > 2) begin
            mismatch($sformatf("target %s illegal manager bits iid=%06b tgt=S%0d",
                               e.kind == EV_TAW ? "AW" : "AR", e.internal_id, e.target));
          end else begin
            k = key(mgr, id);
            if (e.kind == EV_TAW) begin
              if (!wr_pend.exists(k))
                mismatch($sformatf("target AW no live write mgr=%0d id=%0d tgt=S%0d",
                                   mgr, id, e.target));
              else begin
                fabric_pending p = wr_pend[k];
                if (p.target != e.target)
                  mismatch($sformatf("AW misroute mgr=%0d id=%0d exp=S%0d act=S%0d",
                                     mgr, id, p.target, e.target));
                if (p.addr !== e.addr || p.beats != e.beats)
                  mismatch($sformatf("AW payload mgr=%0d id=%0d exp addr=%08x beats=%0d act addr=%08x beats=%0d",
                                     mgr, id, p.addr, p.beats, e.addr, e.beats));
                if (p.tgt_addr_seen)
                  mismatch($sformatf("duplicate target AW mgr=%0d id=%0d", mgr, id));
                p.tgt_addr_seen = 1;
              end
            end else begin
              if (!rd_pend.exists(k))
                mismatch($sformatf("target AR no live read mgr=%0d id=%0d tgt=S%0d",
                                   mgr, id, e.target));
              else begin
                fabric_pending p = rd_pend[k];
                if (p.target != e.target)
                  mismatch($sformatf("AR misroute mgr=%0d id=%0d exp=S%0d act=S%0d",
                                     mgr, id, p.target, e.target));
                if (p.addr !== e.addr || p.beats != e.beats)
                  mismatch($sformatf("AR payload mgr=%0d id=%0d exp addr=%08x beats=%0d act addr=%08x beats=%0d",
                                     mgr, id, p.addr, p.beats, e.addr, e.beats));
                if (p.tgt_addr_seen)
                  mismatch($sformatf("duplicate target AR mgr=%0d id=%0d", mgr, id));
                p.tgt_addr_seen = 1;
              end
            end
          end
        end
        EV_TW: begin
          fabric_pending hit = null;
          checks++;
          foreach (wr_pend[k]) begin
            fabric_pending p = wr_pend[k];
            int beat = p.tgt_w_count;
            if (p.target == e.target && beat < p.beats &&
                beat < p.mgr_w_count &&
                p.exp_w_data[beat] === e.data &&
                p.exp_w_strb[beat] === e.strb &&
                e.last === (beat == p.beats - 1))
              hit = p;
          end
          if (hit == null)
            mismatch($sformatf("target W unmatched/misrouted tgt=S%0d data=%016x strb=%02x last=%b",
                               e.target, e.data, e.strb, e.last));
          else
            hit.tgt_w_count++;
        end
        default: ;
      endcase
    endfunction

    function void check_phase(uvm_phase phase);
      if (wr_pend.size() != 0 || rd_pend.size() != 0)
        `uvm_error("SB_DRAIN", $sformatf("undrained: wr=%0d rd=%0d",
                                         wr_pend.size(), rd_pend.size()))
      if (expected_total >= 0 && completed != expected_total)
        `uvm_error("SB_COUNT", $sformatf("completed=%0d expected=%0d",
                                         completed, expected_total))
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf(
        "admitted_w=%0d admitted_r=%0d completed=%0d checks=%0d mismatches=%0d",
        admitted_w, admitted_r, completed, checks, mismatches), UVM_LOW)
    endfunction
  endclass

  // ------------------------------------------------------------ coverage
  class fabric_coverage extends uvm_subscriber #(fabric_event);
    `uvm_component_utils(fabric_coverage)
    virtual fabric_if vif;

    int s_mgr, s_dir, s_target, s_beats, s_resp, s_outstanding, s_qos;
    int dir_target [2][4];
    int mgr_target [3][4];
    int len_bin [4];
    int resp_count [4];
    int outstanding [3][2];
    int outstanding_max [2];
    int stall_cycles [8];   // aw ar w b r taw tar tw
    int contend_max_aw, contend_max_ar;

    covergroup cg_txn;
      cp_mgr:    coverpoint s_mgr    { bins m[] = {[0:2]}; }
      cp_dir:    coverpoint s_dir    { bins wr = {0}; bins rd = {1}; }
      cp_target: coverpoint s_target { bins t[] = {[0:3]}; }
      cp_len:    coverpoint s_beats  {
        bins len1 = {1}; bins len2_4 = {[2:4]};
        bins len5_8 = {[5:8]}; bins len9_16 = {[9:16]};
      }
      cp_out:    coverpoint s_outstanding {
        bins o1 = {1}; bins o2 = {2}; bins o3 = {3}; bins o4 = {4};
      }
      cp_qos:    coverpoint s_qos { bins zero = {0}; bins nonzero = {[1:15]}; }
      x_dir_target: cross cp_dir, cp_target;
      x_mgr_target: cross cp_mgr, cp_target;
    endgroup

    covergroup cg_resp;
      cp_resp: coverpoint s_resp { bins okay = {0}; bins decerr = {3}; }
      cp_dir:  coverpoint s_dir  { bins wr = {0}; bins rd = {1}; }
      x_dir_resp: cross cp_dir, cp_resp;
    endgroup

    int s_aw_contend, s_ar_contend, s_stall;
    covergroup cg_cycle;
      cp_aw_contend: coverpoint s_aw_contend {
        bins none = {0}; bins one = {1}; bins two = {2}; bins three = {3};
      }
      cp_ar_contend: coverpoint s_ar_contend {
        bins none = {0}; bins one = {1}; bins two = {2}; bins three = {3};
      }
      cp_stall: coverpoint s_stall { bins any_stall = {[1:255]}; bins no_stall = {0}; }
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_txn = new(); cg_resp = new(); cg_cycle = new();
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual fabric_if)::get(this, "", "vif", vif))
        `uvm_fatal("COV", "no vif in config_db")
    endfunction

    function int len_bin_idx(int beats);
      if (beats == 1) return 0;
      if (beats <= 4) return 1;
      if (beats <= 8) return 2;
      return 3;
    endfunction

    function void write(fabric_event e);
      case (e.kind)
        EV_AW, EV_AR: begin
          s_mgr = e.mgr;
          s_dir = (e.kind == EV_AR);
          s_target = decode_target(e.addr);
          s_beats = e.beats;
          s_qos = e.qos;
          outstanding[e.mgr][s_dir]++;
          s_outstanding = outstanding[e.mgr][s_dir];
          if (s_outstanding > outstanding_max[s_dir])
            outstanding_max[s_dir] = s_outstanding;
          dir_target[s_dir][s_target]++;
          mgr_target[e.mgr][s_target]++;
          len_bin[len_bin_idx(e.beats)]++;
          cg_txn.sample();
        end
        EV_B: begin
          outstanding[e.mgr][0]--;
          s_dir = 0; s_resp = e.resp; resp_count[e.resp]++;
          cg_resp.sample();
        end
        EV_R: if (e.last) begin
          outstanding[e.mgr][1]--;
          s_dir = 1; s_resp = e.resp; resp_count[e.resp]++;
          cg_resp.sample();
        end
        default: ;
      endcase
    endfunction

    task run_phase(uvm_phase phase);
      forever begin
        @(negedge vif.clk); #1;
        if (vif.aresetn) begin
          s_aw_contend = $countones(vif.awvalid);
          s_ar_contend = $countones(vif.arvalid);
          if (s_aw_contend > contend_max_aw) contend_max_aw = s_aw_contend;
          if (s_ar_contend > contend_max_ar) contend_max_ar = s_ar_contend;
          s_stall = 0;
          if (|(vif.awvalid & ~vif.awready))  begin stall_cycles[0]++; s_stall |= 1; end
          if (|(vif.arvalid & ~vif.arready))  begin stall_cycles[1]++; s_stall |= 2; end
          if (|(vif.wvalid  & ~vif.wready))   begin stall_cycles[2]++; s_stall |= 4; end
          if (|(vif.bvalid  & ~vif.bready))   begin stall_cycles[3]++; s_stall |= 8; end
          if (|(vif.rvalid  & ~vif.rready))   begin stall_cycles[4]++; s_stall |= 16; end
          if (|(vif.tawvalid & ~vif.tawready)) begin stall_cycles[5]++; s_stall |= 32; end
          if (|(vif.tarvalid & ~vif.tarready)) begin stall_cycles[6]++; s_stall |= 64; end
          if (|(vif.twvalid & ~vif.twready))   begin stall_cycles[7]++; s_stall |= 128; end
          cg_cycle.sample();
        end
      end
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("COV", $sformatf("cg_txn=%.2f%% cg_resp=%.2f%% cg_cycle=%.2f%%",
                cg_txn.get_coverage(), cg_resp.get_coverage(),
                cg_cycle.get_coverage()), UVM_LOW)
      `uvm_info("COV", $sformatf(
        "dir_target WR[S0=%0d S1=%0d S2=%0d S3=%0d] RD[S0=%0d S1=%0d S2=%0d S3=%0d]",
        dir_target[0][0], dir_target[0][1], dir_target[0][2], dir_target[0][3],
        dir_target[1][0], dir_target[1][1], dir_target[1][2], dir_target[1][3]), UVM_LOW)
      for (int m = 0; m < 3; m++)
        `uvm_info("COV", $sformatf("mgr%0d_target[S0=%0d S1=%0d S2=%0d S3=%0d]",
                  m, mgr_target[m][0], mgr_target[m][1],
                  mgr_target[m][2], mgr_target[m][3]), UVM_LOW)
      `uvm_info("COV", $sformatf(
        "len_bins[1=%0d 2-4=%0d 5-8=%0d 9-16=%0d] resp[OKAY=%0d DECERR=%0d] outstanding_max[WR=%0d RD=%0d] contend_max[AW=%0d AR=%0d]",
        len_bin[0], len_bin[1], len_bin[2], len_bin[3],
        resp_count[0], resp_count[3],
        outstanding_max[0], outstanding_max[1],
        contend_max_aw, contend_max_ar), UVM_LOW)
      `uvm_info("COV", $sformatf(
        "stall_cycles[AW=%0d AR=%0d W=%0d B=%0d R=%0d TAW=%0d TAR=%0d TW=%0d]",
        stall_cycles[0], stall_cycles[1], stall_cycles[2], stall_cycles[3],
        stall_cycles[4], stall_cycles[5], stall_cycles[6], stall_cycles[7]), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------- env
  class fabric_env extends uvm_env;
    `uvm_component_utils(fabric_env)
    fabric_agent agent [3];
    fabric_target_monitor tgt_mon;
    fabric_scoreboard sb;
    fabric_coverage cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      for (int i = 0; i < 3; i++) begin
        uvm_config_db#(int)::set(this, $sformatf("agent%0d", i), "mgr", i);
        agent[i] = fabric_agent::type_id::create($sformatf("agent%0d", i), this);
      end
      tgt_mon = fabric_target_monitor::type_id::create("tgt_mon", this);
      sb  = fabric_scoreboard::type_id::create("sb", this);
      cov = fabric_coverage::type_id::create("cov", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      for (int i = 0; i < 3; i++) begin
        agent[i].mon.ap.connect(sb.imp_mgr);
        agent[i].mon.ap.connect(cov.analysis_export);
      end
      tgt_mon.ap.connect(sb.imp_tgt);
      tgt_mon.ap.connect(cov.analysis_export);
    endfunction
  endclass

  // -------------------------------------------------------------- tests
  class fabric_base_test extends uvm_test;
    fabric_env env;
    virtual fabric_if vif;
    int seed = 1;
    int n = 36;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      void'($value$plusargs("SEED=%d", seed));
      void'($value$plusargs("N=%d", n));
      if (!uvm_config_db#(virtual fabric_if)::get(this, "", "vif", vif))
        `uvm_fatal("TEST", "no vif in config_db")
      env = fabric_env::type_id::create("env", this);
    endfunction

    task run_vseq(string mode, int phase, int cnt);
      fabric_vseq vs = fabric_vseq::type_id::create("vseq");
      for (int i = 0; i < 3; i++) vs.sqr[i] = env.agent[i].sqr;
      vs.mode = mode; vs.phase = phase; vs.seed = seed; vs.n = cnt;
      vs.start(null);
    endtask

    task drain(int expected);
      env.sb.expected_total = expected;
      fork
        begin
          wait (env.sb.completed >= expected);
        end
        begin
          repeat (100000) @(posedge vif.clk);
          `uvm_fatal("TEST", $sformatf("drain timeout completed=%0d expected=%0d",
                                       env.sb.completed, expected))
        end
      join_any
      disable fork;
      repeat (20) @(posedge vif.clk);
    endtask

    function void final_phase(uvm_phase phase);
      uvm_report_server rs = uvm_report_server::get_server();
      int errs = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
      $display("FABRIC_UVM_RESULT %s test=%s seed=%0d completed=%0d checks=%0d mismatches=%0d uvm_errors=%0d",
               (errs == 0) ? "PASS" : "FAIL", get_name(), seed,
               env.sb.completed, env.sb.checks, env.sb.mismatches, errs);
    endfunction
  endclass

  class fabric_random_test extends fabric_base_test;
    `uvm_component_utils(fabric_random_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_vseq("random", 0, n);
      drain(3 * n);
      phase.drop_objection(this);
    endtask
  endclass

  class fabric_directed_test extends fabric_base_test;
    `uvm_component_utils(fabric_directed_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_vseq("directed", 0, 0);       // 8/mgr: every target, both dirs
      drain(24);
      run_vseq("directed", 1, 0);       // RAW write S0 slot 10
      drain(27);
      run_vseq("directed", 2, 0);       // RAW read-back (data checked)
      drain(30);
      phase.drop_objection(this);
    endtask
  endclass

  class fabric_contention_test extends fabric_base_test;
    `uvm_component_utils(fabric_contention_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      int cnt = (n == 36) ? 24 : n;
      phase.raise_objection(this);
      run_vseq("contention", 0, cnt);   // all managers -> S0 (RR arbitration)
      drain(3 * cnt);
      phase.drop_objection(this);
    endtask
  endclass

  class fabric_outstanding_test extends fabric_base_test;
    `uvm_component_utils(fabric_outstanding_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_vseq("outstanding", 0, 0);    // 4 reads/mgr, one per target
      drain(12);
      run_vseq("outstanding", 1, 0);    // 4 writes/mgr, one per target
      drain(24);
      phase.drop_objection(this);
    endtask
  endclass

endpackage

`endif
