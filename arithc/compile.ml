(* MIPS code generation for the Arith language *)

open Format
open Mips
open Ast

(* exception to signal an undefined variable *)
exception VarUndef of string

(* Frame size, in octets (each local variable will occupy 4 octets of memory,
   i.e. 8 * 4 = 32 bits.) *)
let frame_size = ref 0

(* Global variables are stores in the hashtable *)
let (genv : (string, unit) Hashtbl.t) = Hashtbl.create 17

(* For the local variables, we are using an association map whose keys are
   local variable names (strings) and for each variable the associated value
   is its position (in octets) on the stack w.r.t. $fp. *)
module StrMap = Map.Make(String)

(* Compiling expressions. *)
let compile_expr =
  (* Recursive function compile_expr used to generate MIPS code of the
     abstract syntax tree associated with a value of type Ast.expr;
     at the end of the execution of this code, the translation of value must be
     placed at the top of the pile *)
  let rec comprec (env : int StrMap.t) (next : int) (e : Ast.expr) : Mips.text =
    match e with
    | Cst i ->
      (* Load immediate into $a0, then push to stack *)
      li a0 i ++
      push a0
    | Var x ->
      begin try
        (* If it's a local variable, find its offset and load from the frame pointer ($fp) *)
        let offset = StrMap.find x env in
        lw a0 areg (-offset, fp) ++
        push a0
      with Not_found ->
        (* If it's global, register it in genv and load its value from its label *)
        if not (Hashtbl.mem genv x) then raise (VarUndef x);
        la a0 alab x ++
        lw a0 areg (0, a0) ++
        push a0
      end
    | Binop (o,e1,e2)->
      (* Compile left, then right. Then pop right into $t1, left into $t0 *)
      comprec env next e1 ++
      comprec env next e2 ++
      pop t1 ++
      pop t0 ++
      (match o with
       | Add -> add a0 t0 oreg t1
       | Sub -> sub a0 t0 oreg t1
       | Mul -> mul a0 t0 oreg t1
       | Div -> div a0 t0 oreg t1) ++
      push a0
    | Letin (x,e1,e2) ->
      if !frame_size = next then frame_size := 4 + !frame_size;
      (* Compile e1, which puts the value of x at the top of the stack *)
      comprec env next e1 ++
      (* Compile e2 with the new environment where x is stored at offset 'next' *)
      comprec (StrMap.add x next env) (next + 4) e2 ++
      (* After e2 evaluates, its result is on top of the stack.
         We need to remove the local variable 'x' from the stack but keep e2's result. *)
      pop a0 ++       (* Pop e2's result into $a0 *)
      popn 4 ++       (* Remove 'x' from the stack (deallocate 4 bytes) *)
      push a0         (* Put e2's result back on top of the stack *)
  in
  comprec StrMap.empty 0

(* Instruction compilation *)
let compile_instr (i : Ast.stmt): Mips.text =
  match i with
  | Set (x, e) ->
      (* Record the variable in the global environment if it's new *)
      Hashtbl.replace genv x ();
      (* Compile the expression, which leaves the result on the stack *)
      compile_expr e ++
      (* Pop the result and store it in the global variable's address *)
      pop a0 ++
      la t0 alab x ++
      sw a0 areg (0, t0)
  | Print e ->
      (* Compile expression, pop result into $a0 *)
      compile_expr e ++
      pop a0 ++
      (* MIPS syscall 1 prints an integer *)
      li v0 1 ++
      syscall ++
      (* MIPS syscall 4 prints a string (newline) *)
      la a0 alab "newline" ++
      li v0 4 ++
      syscall


(* Program p compilation and writing the MIPS in the output ofile. *)
let compile_program p ofile =
  let code = List.map compile_instr p in
  let code = List.fold_right (++) code nop in
  let p =
    { text =
        label "main" ++
        (* TODO 3 (Setup): Initialize frame pointer to match stack pointer *)
        move fp sp ++
        
        code ++
        
        (* TODO 3 (Teardown): Exit the program cleanly using syscall 10 *)
        li v0 10 ++
        syscall;
      data =
        Hashtbl.fold (fun x _ l -> label x ++ dword [0] ++ l) genv
          (label "newline" ++ asciiz "\n")
    }
  in
  let f = open_out ofile in
  let fmt = formatter_of_out_channel f in
  Mips.print_program fmt p;
  (* we "flush" the buffer to make sure that everything has been written
     before we close it. *)
  fprintf fmt "@?";
  close_out f
