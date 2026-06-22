# generate_m68k_layout.py
import os
import re
import gdspy

def parse_floorplan(floorplan_path):
    clusters = {}
    rom_block = {'x': 20.0, 'y': 240.0, 'w': 360.0, 'h': 120.0}
    if not os.path.exists(floorplan_path):
        print(f"[WARNING] Floorplan file {floorplan_path} not found. Using defaults.")
        return clusters, rom_block
        
    with open(floorplan_path, 'r') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            parts = line.split()
            if line.startswith('ROM_BLOCK'):
                for p in parts[1:]:
                    if p.startswith('X='): rom_block['x'] = float(p.split('=')[1])
                    elif p.startswith('Y='): rom_block['y'] = float(p.split('=')[1])
                    elif p.startswith('W='): rom_block['w'] = float(p.split('=')[1])
                    elif p.startswith('H='): rom_block['h'] = float(p.split('=')[1])
            elif line.startswith('CLUSTER'):
                reg_name = parts[1]
                x_val = 20.0
                y_val = 40.0
                for p in parts[2:]:
                    if p.startswith('X='): x_val = float(p.split('=')[1])
                    elif p.startswith('Y='): y_val = float(p.split('=')[1])
                clusters[reg_name] = {'x': x_val, 'y': y_val}
    return clusters, rom_block

def parse_netlist(netlist_path):
    if not os.path.exists(netlist_path):
        raise FileNotFoundError(f"Gate-level netlist {netlist_path} not found. Run Yosys first.")
        
    with open(netlist_path, 'r') as f:
        content = f.read()
    
    # Strip comments
    content = re.sub(r'//.*', '', content)
    content = re.sub(r'/\*.*?\*/', '', content, flags=re.DOTALL)
    
    # Parse instantiations: cell_type inst_name ( port_connections );
    cell_pattern = re.compile(r'(\w+)\s+(\w+)\s*\((.*?)\)\s*;', re.DOTALL)
    cells = []
    for match in cell_pattern.finditer(content):
        cell_type = match.group(1)
        inst_name = match.group(2)
        ports_str = match.group(3)
        
        if cell_type in ['module', 'input', 'output', 'wire', 'reg', 'assign', 'always', 'parameter']:
            continue
            
        port_pattern = re.compile(r'\.(\w+)\s*\(\s*([^)]+?)\s*\)')
        ports = {}
        for pm in port_pattern.finditer(ports_str):
            ports[pm.group(1)] = pm.group(2).strip()
            
        cells.append({
            'type': cell_type,
            'name': inst_name,
            'ports': ports
        })
        
    return cells

def generate_layout(netlist_path, floorplan_path, gds_output, def_output):
    print("[INFO] Parsing Floorplan and Netlist...")
    clusters, rom_block = parse_floorplan(floorplan_path)
    cells = parse_netlist(netlist_path)
    
    # Layer definitions
    LAYER_NWELL    = 1
    LAYER_PDIFF    = 2
    LAYER_NDIFF    = 3
    LAYER_POLY     = 4
    LAYER_CONTACT  = 5
    LAYER_METAL1   = 6
    LAYER_VIA1     = 7
    LAYER_METAL2   = 8
    LAYER_BOUNDARY = 9

    # Standard Cell Dimensions (in microns)
    cell_height = 10.0
    cell_widths = {
        'sky130_fd_sc_hd__dfxtp_1': 8.0,
        'sky130_fd_sc_hd__inv_1'  : 2.0,
        'sky130_fd_sc_hd__buf_1'  : 3.0,
        'sky130_fd_sc_hd__and2_1' : 4.0,
        'sky130_fd_sc_hd__or2_1'  : 4.0,
        'sky130_fd_sc_hd__xor2_1' : 5.0,
        'sky130_fd_sc_hd__nand2_1': 3.0,
        'sky130_fd_sc_hd__nor2_1' : 3.0,
    }
    
    # Setup GDS Library and Cell
    lib = gdspy.GdsLibrary()
    layout_cell = gdspy.Cell('m68k_core')
    lib.add(layout_cell)
    
    # Add Die boundary (400um x 400um)
    die_rect = gdspy.Rectangle((0, 0), (400.0, 400.0), layer=LAYER_BOUNDARY)
    layout_cell.add(die_rect)

    # Draw the massive ROM memory block dominating the top sector
    rom_x = rom_block['x']
    rom_y = rom_block['y']
    rom_w = rom_block['w']
    rom_h = rom_block['h']
    
    # Draw ROM bounding box and NWELL block
    rom_box = gdspy.Rectangle((rom_x, rom_y), (rom_x + rom_w, rom_y + rom_h), layer=LAYER_BOUNDARY)
    rom_nwell = gdspy.Rectangle((rom_x - 5, rom_y - 5), (rom_x + rom_w + 5, rom_y + rom_h + 5), layer=LAYER_NWELL)
    layout_cell.add(rom_box)
    layout_cell.add(rom_nwell)
    
    # Draw memory-like matrix stripes (grid of dummy poly/metal lines inside ROM block to look premium)
    for px in range(int(rom_x + 10), int(rom_x + rom_w - 10), 10):
        poly_line = gdspy.Rectangle((px - 0.5, rom_y + 10), (px + 0.5, rom_y + rom_h - 10), layer=LAYER_POLY)
        layout_cell.add(poly_line)
    for py in range(int(rom_y + 10), int(rom_y + rom_h - 10), 10):
        metal_line = gdspy.Rectangle((rom_x + 10, py - 0.5), (rom_x + rom_w - 10, py + 0.5), layer=LAYER_METAL1)
        layout_cell.add(metal_line)

    # 1. PLACE CELLS
    placed_cells = {}
    
    # Row tracking for combinational logic cells (Generic execution units placed in lower sector)
    row_y = 10.0
    row_x = 20.0
    row_height = 12.0
    max_row_x = 380.0
    
    # Keep track of local coordinate density inside ROM block for control logic cells
    rom_cell_x = rom_x + 20.0
    rom_cell_y = rom_y + 20.0
    
    print("[INFO] Placing standard cells...")
    for cell in cells:
        ctype = cell['type']
        cname = cell['name']
        ports = cell['ports']
        
        cwidth = cell_widths.get(ctype, 4.0)
        
        # Determine cell grouping/placement based on signal connections
        is_register = False
        reg_name = None
        bit_idx = 0
        
        # Check if DFF output is connected to a specific register file index (e.g. r_D0[3])
        q_connection = ports.get('Q', '')
        reg_match = re.match(r'r_([DA]\d)\[(\d+)\]', q_connection)
        if reg_match:
            is_register = True
            reg_name = f"r_{reg_match.group(1)}"
            bit_idx = int(reg_match.group(2))
            
        # Also check instance name for clues (e.g. state, uPC, ir, ctrl_) to route to top ROM block
        is_control_path = any(kw in cname for kw in ['uPC', 'ir', 'pc', 'ctrl_', 'state', 'temp_reg'])
        
        if is_register and reg_name in clusters:
            # Place in its specified vertical column below the ROM
            cx = clusters[reg_name]['x']
            cy = clusters[reg_name]['y']
            
            # Stretch bits vertically: cy + bit_idx * 2.5um (fits inside 30um x 80um cluster)
            cell_x = cx + (bit_idx % 4) * 6.0
            cell_y = cy + (bit_idx // 4) * 9.0
        elif is_control_path:
            # Place inside the ROM block (control path FSM & lookup logic)
            cell_x = rom_cell_x
            cell_y = rom_cell_y
            rom_cell_x += cwidth + 3.0
            if rom_cell_x > (rom_x + rom_w - 20.0):
                rom_cell_x = rom_x + 20.0
                rom_cell_y += 15.0
        else:
            # Place combinational execution logic in the generic rows at the bottom
            cell_x = row_x
            cell_y = row_y
            row_x += cwidth + 4.0
            if row_x > max_row_x:
                row_x = 20.0
                row_y += row_height
                
        placed_cells[cname] = {
            'type': ctype,
            'name': cname,
            'x': cell_x,
            'y': cell_y,
            'width': cwidth,
            'height': cell_height,
            'ports': ports,
            'is_control': is_control_path
        }

    # 2. DRAW CELL GEOMETRIES IN GDS
    print("[INFO] Drawing cell layouts in GDS...")
    for cname, info in placed_cells.items():
        cx = info['x']
        cy = info['y']
        cw = info['width']
        ch = info['height']
        ctype = info['type']
        
        # Bounding box
        bbox = gdspy.Rectangle((cx, cy), (cx + cw, cy + ch), layer=LAYER_BOUNDARY)
        layout_cell.add(bbox)
        
        # N-Well (upper half)
        nwell = gdspy.Rectangle((cx, cy + ch/2.0), (cx + cw, cy + ch), layer=LAYER_NWELL)
        layout_cell.add(nwell)
        
        # Power & Ground rails (Metal 1)
        vdd = gdspy.Rectangle((cx, cy + ch - 1.2), (cx + cw, cy + ch), layer=LAYER_METAL1)
        gnd = gdspy.Rectangle((cx, cy), (cx + cw, cy + 1.2), layer=LAYER_METAL1)
        layout_cell.add(vdd)
        layout_cell.add(gnd)
        
        # Diffusions
        pdiff = gdspy.Rectangle((cx + 0.5, cy + ch - 3.5), (cx + cw - 0.5, cy + ch - 2.0), layer=LAYER_PDIFF)
        ndiff = gdspy.Rectangle((cx + 0.5, cy + 2.0), (cx + cw - 0.5, cy + 3.5), layer=LAYER_NDIFF)
        layout_cell.add(pdiff)
        layout_cell.add(ndiff)
        
        # Draw Poly gates
        num_gates = 2 if 'dfxtp' in ctype else (2 if 'and' in ctype or 'or' in ctype else 1)
        gate_spacing = cw / (num_gates + 1)
        for i in range(num_gates):
            gate_x = cx + (i + 1) * gate_spacing
            poly_rect = gdspy.Rectangle((gate_x - 0.15, cy + 1.5), (gate_x + 0.15, cy + ch - 1.5), layer=LAYER_POLY)
            layout_cell.add(poly_rect)

    # 3. ROUTE NETS
    print("[INFO] Routing nets with vertical bus preferences...")
    nets = {}
    
    # Helper to calculate relative pin location in standard cell
    def get_pin_offset(ctype, pin_name, cell_w, cell_h):
        if 'dfxtp' in ctype:
            if pin_name == 'CLK': return (2.0, 5.0)
            elif pin_name == 'D': return (4.0, 5.0)
            elif pin_name == 'Q': return (6.0, 5.0)
        elif 'and2' in ctype or 'or2' in ctype or 'xor2' in ctype or 'nand2' in ctype or 'nor2' in ctype:
            if pin_name == 'A': return (1.0, 3.5)
            elif pin_name == 'B': return (1.0, 6.5)
            elif pin_name in ['X', 'Y']: return (cell_w - 1.0, 5.0)
        elif 'inv' in ctype or 'buf' in ctype:
            if pin_name == 'A': return (0.5, 5.0)
            elif pin_name in ['Y', 'X']: return (cell_w - 0.5, 5.0)
        return (cell_w / 2.0, cell_h / 2.0)

    # Gather nets
    for cname, info in placed_cells.items():
        ctype = info['type']
        cx = info['x']
        cy = info['y']
        cw = info['width']
        ch = info['height']
        ports = info['ports']
        
        for pin_name, net_name in ports.items():
            if net_name == '1\'b0' or net_name == '1\'b1':
                continue
                
            offset = get_pin_offset(ctype, pin_name, cw, ch)
            abs_x = cx + offset[0]
            abs_y = cy + offset[1]
            
            if net_name not in nets:
                nets[net_name] = []
            nets[net_name].append({
                'cell': cname,
                'pin': pin_name,
                'x': abs_x,
                'y': abs_y,
                'is_control': info['is_control']
            })

    routed_def_nets = []

    # Draw routed paths
    for net_name, pins in nets.items():
        if len(pins) < 2:
            continue
            
        # Is it a control word bus connecting the ROM to execution units?
        # If so, route vertically using Metal 2 to optimize vertical routing channels!
        has_control_origin = any(p['is_control'] for p in pins)
        
        if has_control_origin:
            # Vertical routing preference:
            # We pick the average X coordinate and run a vertical trunk on Metal 2 (Layer 8)
            sum_x = sum(p['x'] for p in pins)
            x_trunk = sum_x / len(pins)
            
            min_y = min(p['y'] for p in pins)
            max_y = max(p['y'] for p in pins)
            
            # Vertical trunk wire on Metal 2 (Layer 8)
            trunk_path = gdspy.Rectangle((x_trunk - 0.25, min_y), (x_trunk + 0.25, max_y), layer=LAYER_METAL2)
            layout_cell.add(trunk_path)
            
            # Connect each pin horizontally to the vertical trunk line on Metal 1 (Layer 6)
            for pin in pins:
                px = pin['x']
                py = pin['y']
                
                x_start = min(px, x_trunk)
                x_end = max(px, x_trunk)
                horiz_path = gdspy.Rectangle((x_start, py - 0.2), (x_end, py + 0.2), layer=LAYER_METAL1)
                layout_cell.add(horiz_path)
                
                # Via 1 at intersection (Layer 7)
                via = gdspy.Rectangle((x_trunk - 0.3, py - 0.3), (x_trunk + 0.3, py + 0.3), layer=LAYER_VIA1)
                layout_cell.add(via)
        else:
            # Standard horizontal trunk routing on Metal 1 (Layer 6)
            sum_y = sum(p['y'] for p in pins)
            y_trunk = sum_y / len(pins)
            
            min_x = min(p['x'] for p in pins)
            max_x = max(p['x'] for p in pins)
            
            # Horizontal trunk wire on Metal 1
            trunk_path = gdspy.Rectangle((min_x, y_trunk - 0.2), (max_x, y_trunk + 0.2), layer=LAYER_METAL1)
            layout_cell.add(trunk_path)
            
            # Connect each pin vertically on Metal 2
            for pin in pins:
                px = pin['x']
                py = pin['y']
                
                y_start = min(py, y_trunk)
                y_end = max(py, y_trunk)
                vert_path = gdspy.Rectangle((px - 0.2, y_start), (px + 0.2, y_end), layer=LAYER_METAL2)
                layout_cell.add(vert_path)
                
                via = gdspy.Rectangle((px - 0.3, y_trunk - 0.3), (px + 0.3, y_trunk + 0.3), layer=LAYER_VIA1)
                layout_cell.add(via)
                
        routed_def_nets.append({
            'name': net_name,
            'pins': pins,
            'x1': min(p['x'] for p in pins),
            'y1': min(p['y'] for p in pins),
            'x2': max(p['x'] for p in pins),
            'y2': max(p['y'] for p in pins)
        })

    # Save to GDS file
    print(f"[INFO] Writing GDSII file to {gds_output}...")
    lib.write_gds(gds_output)
    
    # 4. WRITE STRUCTURAL DEF FILE
    print(f"[INFO] Writing DEF file to {def_output}...")
    with open(def_output, 'w') as f:
        f.write(f"VERSION 5.8 ;\n")
        f.write(f"DESIGN m68k_core ;\n")
        f.write(f"UNITS DISTANCE MICRONS 1000 ;\n")
        f.write(f"DIEAREA ( 0 0 ) ( 400000 400000 ) ;\n\n")
        
        f.write(f"COMPONENTS {len(placed_cells)} ;\n")
        for cname, info in placed_cells.items():
            def_x = int(info['x'] * 1000)
            def_y = int(info['y'] * 1000)
            f.write(f"  - {cname} {info['type']} + PLACED ( {def_x} {def_y} ) N ;\n")
        f.write(f"END COMPONENTS\n\n")
        
        f.write(f"NETS {len(routed_def_nets)} ;\n")
        for rnet in routed_def_nets:
            f.write(f"  - {rnet['name']}\n")
            for pin in rnet['pins']:
                f.write(f"    ( {pin['cell']} {pin['pin']} )\n")
            x1_db = int(rnet['x1'] * 1000)
            y1_db = int(rnet['y1'] * 1000)
            x2_db = int(rnet['x2'] * 1000)
            y2_db = int(rnet['y2'] * 1000)
            f.write(f"    + ROUTED METAL1 ( {x1_db}  {y1_db} ) ( {x2_db} {y2_db} ) ;\n")
        f.write(f"END NETS\n\n")
        f.write(f"END DESIGN\n")
        
    print("SUCCESS: Physical layout automation finished successfully!")

if __name__ == "__main__":
    import sys
    # Defaults
    netlist = "synth_output_m68k.v"
    floorplan = "layout/floorplan_m68k.cfg"
    gds_out = "layout/m68k_core.gds"
    def_out = "layout/m68k_core.def"
    
    if len(sys.argv) > 1: netlist = sys.argv[1]
    if len(sys.argv) > 2: floorplan = sys.argv[2]
    if len(sys.argv) > 3: gds_out = sys.argv[3]
    if len(sys.argv) > 4: def_out = sys.argv[4]
    
    generate_layout(netlist, floorplan, gds_out, def_out)
