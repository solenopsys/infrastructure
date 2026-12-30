// Lean compiler output
// Module: ZAir.Semantics
// Imports: public import Init public meta import Init
#include <lean/lean.h>
#if defined(__clang__)
#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wunused-label"
#elif defined(__GNUC__) && !defined(__CLANG__)
#pragma GCC diagnostic ignored "-Wunused-parameter"
#pragma GCC diagnostic ignored "-Wunused-label"
#pragma GCC diagnostic ignored "-Wunused-but-set-variable"
#endif
#ifdef __cplusplus
extern "C" {
#endif
lean_object* l_BitVec_toInt(lean_object*, lean_object*);
lean_object* lean_int_mul(lean_object*, lean_object*);
lean_object* lean_nat_to_int(lean_object*);
lean_object* lean_nat_sub(lean_object*, lean_object*);
lean_object* l_Int_pow(lean_object*, lean_object*);
lean_object* lean_int_neg(lean_object*);
uint8_t lean_int_dec_le(lean_object*, lean_object*);
uint8_t lean_int_dec_lt(lean_object*, lean_object*);
lean_object* l_BitVec_mul(lean_object*, lean_object*, lean_object*);
lean_object* l_Function_comp(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
uint8_t lean_nat_dec_lt(lean_object*, lean_object*);
lean_object* lean_nat_shiftr(lean_object*, lean_object*);
lean_object* lean_nat_add(lean_object*, lean_object*);
lean_object* lean_nat_pow(lean_object*, lean_object*);
lean_object* l_BitVec_add(lean_object*, lean_object*, lean_object*);
uint8_t lean_string_dec_eq(lean_object*, lean_object*);
uint8_t lean_nat_dec_le(lean_object*, lean_object*);
lean_object* l_BitVec_sub(lean_object*, lean_object*, lean_object*);
lean_object* lean_obj_tag_nat(lean_object*);
lean_object* l_BitVec_setWidth(lean_object*, lean_object*, lean_object*);
lean_object* l_BitVec_sshiftRight(lean_object*, lean_object*, lean_object*);
lean_object* lean_nat_lor(lean_object*, lean_object*);
lean_object* lean_nat_lxor(lean_object*, lean_object*);
lean_object* l_Repr_addAppParen(lean_object*, lean_object*);
lean_object* l_String_quote(lean_object*);
lean_object* lean_int_add(lean_object*, lean_object*);
lean_object* lean_nat_land(lean_object*, lean_object*);
uint8_t lean_nat_dec_eq(lean_object*, lean_object*);
lean_object* lean_nat_mod(lean_object*, lean_object*);
lean_object* l_BitVec_shiftLeft(lean_object*, lean_object*, lean_object*);
lean_object* lean_int_sub(lean_object*, lean_object*);
lean_object* l_BitVec_ofNat(lean_object*, lean_object*);
lean_object* lean_nat_mul(lean_object*, lean_object*);
lean_object* lean_nat_div(lean_object*, lean_object*);
lean_object* l_BitVec_not(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorIdx___impl(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorIdx___impl___boxed(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_overflow_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_overflow_elim(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_divByZero_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_divByZero_elim(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unreachable_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unreachable_elim(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfBounds_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfBounds_elim(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim(lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.outOfBounds"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__0 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__0_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__0_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__1 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__1_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__2_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.unreachable"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__2 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__2_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__3_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__2_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__3 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__3_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__4_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 21, .m_capacity = 21, .m_length = 20, .m_data = "ZAir.Fault.divByZero"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__4 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__4_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__5_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__4_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__5 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__5_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__6_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 20, .m_capacity = 20, .m_length = 19, .m_data = "ZAir.Fault.overflow"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__6 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__6_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__7_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__6_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__7 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__7_value;
static lean_once_cell_t lp_z__air_ZAir_instReprFault_repr___closed__8_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_instReprFault_repr___closed__8;
static lean_once_cell_t lp_z__air_ZAir_instReprFault_repr___closed__9_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_instReprFault_repr___closed__9;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__10_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.unsupported"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__10 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__10_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__11_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__10_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__11 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__11_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__12_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__11_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__12 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__12_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr___boxed(lean_object*, lean_object*);
static const lean_closure_object lp_z__air_ZAir_instReprFault___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instReprFault_repr___boxed, .m_arity = 2, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instReprFault___closed__0 = (const lean_object*)&lp_z__air_ZAir_instReprFault___closed__0_value;
LEAN_EXPORT const lean_object* lp_z__air_ZAir_instReprFault = (const lean_object*)&lp_z__air_ZAir_instReprFault___closed__0_value;
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqFault_beq(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqFault_beq___boxed(lean_object*, lean_object*);
static const lean_closure_object lp_z__air_ZAir_instBEqFault___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instBEqFault_beq___boxed, .m_arity = 2, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instBEqFault___closed__0 = (const lean_object*)&lp_z__air_ZAir_instBEqFault___closed__0_value;
LEAN_EXPORT const lean_object* lp_z__air_ZAir_instBEqFault = (const lean_object*)&lp_z__air_ZAir_instBEqFault___closed__0_value;
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault_decEq(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault_decEq___boxed(lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg___boxed(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_string_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 15, .m_capacity = 15, .m_length = 14, .m_data = "ZAir.Result.ok"};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__0 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__0_value;
static const lean_ctor_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__0_value)}};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__1 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__1_value;
static const lean_ctor_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__2_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__1_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__2 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__2_value;
static const lean_string_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__3_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 18, .m_capacity = 18, .m_length = 17, .m_data = "ZAir.Result.fault"};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__3 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__3_value;
static const lean_ctor_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__4_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__3_value)}};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__4 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__4_value;
static const lean_ctor_object lp_z__air_ZAir_instReprResult_repr___redArg___closed__5_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__4_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___closed__5 = (const lean_object*)&lp_z__air_ZAir_instReprResult_repr___redArg___closed__5_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult___redArg(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult(lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult___redArg(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult(lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__0(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__1(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__2(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__3(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__4(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__5(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__6(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__7(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__9(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__10(lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__0, .m_arity = 4, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__0 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__0_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__1, .m_arity = 4, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__1 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__1_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__2_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__2, .m_arity = 2, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__2 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__2_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__3_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__3, .m_arity = 4, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__3 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__3_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__4_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__4, .m_arity = 1, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__4 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__4_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__5_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*2, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__6, .m_arity = 6, .m_num_fixed = 2, .m_objs = {((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__4_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__3_value)} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__5 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__5_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__6_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*1, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__9, .m_arity = 5, .m_num_fixed = 1, .m_objs = {((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__3_value)} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__6 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__6_value;
static const lean_closure_object lp_z__air_ZAir_instMonadResult___closed__7_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_closure_object) + sizeof(void*)*0, .m_other = 0, .m_tag = 245}, .m_fun = (void*)lp_z__air_ZAir_instMonadResult___lam__10, .m_arity = 4, .m_num_fixed = 0, .m_objs = {} };
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__7 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__7_value;
static const lean_ctor_object lp_z__air_ZAir_instMonadResult___closed__8_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 0}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__0_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__1_value)}};
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__8 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__8_value;
static const lean_ctor_object lp_z__air_ZAir_instMonadResult___closed__9_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*5 + 0, .m_other = 5, .m_tag = 0}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__8_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__2_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__5_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__6_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__7_value)}};
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__9 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__9_value;
static const lean_ctor_object lp_z__air_ZAir_instMonadResult___closed__10_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 0}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__9_value),((lean_object*)&lp_z__air_ZAir_instMonadResult___closed__3_value)}};
static const lean_object* lp_z__air_ZAir_instMonadResult___closed__10 = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__10_value;
LEAN_EXPORT const lean_object* lp_z__air_ZAir_instMonadResult = (const lean_object*)&lp_z__air_ZAir_instMonadResult___closed__10_value;
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_uadd___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(0) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_uadd___closed__0 = (const lean_object*)&lp_z__air_ZAir_uadd___closed__0_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap___boxed(lean_object*, lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_uaddOverflow___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_uaddOverflow___closed__0;
static lean_once_cell_t lp_z__air_ZAir_uaddOverflow___closed__1_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_uaddOverflow___closed__1;
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul___boxed(lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_udiv___redArg___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_udiv___redArg___closed__0 = (const lean_object*)&lp_z__air_ZAir_udiv___redArg___closed__0_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_boolNot___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 0}, .m_objs = {((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_boolNot___closed__0 = (const lean_object*)&lp_z__air_ZAir_boolNot___closed__0_value;
static const lean_ctor_object lp_z__air_ZAir_boolNot___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 0}, .m_objs = {((lean_object*)(((size_t)(0) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_boolNot___closed__1 = (const lean_object*)&lp_z__air_ZAir_boolNot___closed__1_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot(uint8_t);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot___boxed(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd(uint8_t, uint8_t);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr(uint8_t, uint8_t);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt(lean_object*, uint8_t);
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt___boxed(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorIdx___impl(lean_object* v_x_1_){
_start:
{
lean_object* v___x_2_; 
v___x_2_ = lean_obj_tag_nat(v_x_1_);
return v___x_2_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorIdx___impl___boxed(lean_object* v_x_3_){
_start:
{
lean_object* v_res_4_; 
v_res_4_ = lp_z__air_ZAir_Fault_ctorIdx___impl(v_x_3_);
lean_dec(v_x_3_);
return v_res_4_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim___redArg(lean_object* v_t_5_, lean_object* v_k_6_){
_start:
{
if (lean_obj_tag(v_t_5_) == 4)
{
lean_object* v_tag_7_; lean_object* v___x_8_; 
v_tag_7_ = lean_ctor_get(v_t_5_, 0);
lean_inc_ref(v_tag_7_);
lean_dec_ref_known(v_t_5_, 1);
v___x_8_ = lean_apply_1(v_k_6_, v_tag_7_);
return v___x_8_;
}
else
{
lean_dec(v_t_5_);
return v_k_6_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim(lean_object* v_motive_9_, lean_object* v_ctorIdx_10_, lean_object* v_t_11_, lean_object* v_h_12_, lean_object* v_k_13_){
_start:
{
lean_object* v___x_14_; 
v___x_14_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_11_, v_k_13_);
return v___x_14_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_ctorElim___boxed(lean_object* v_motive_15_, lean_object* v_ctorIdx_16_, lean_object* v_t_17_, lean_object* v_h_18_, lean_object* v_k_19_){
_start:
{
lean_object* v_res_20_; 
v_res_20_ = lp_z__air_ZAir_Fault_ctorElim(v_motive_15_, v_ctorIdx_16_, v_t_17_, v_h_18_, v_k_19_);
lean_dec(v_ctorIdx_16_);
return v_res_20_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_overflow_elim___redArg(lean_object* v_t_21_, lean_object* v_overflow_22_){
_start:
{
lean_object* v___x_23_; 
v___x_23_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_21_, v_overflow_22_);
return v___x_23_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_overflow_elim(lean_object* v_motive_24_, lean_object* v_t_25_, lean_object* v_h_26_, lean_object* v_overflow_27_){
_start:
{
lean_object* v___x_28_; 
v___x_28_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_25_, v_overflow_27_);
return v___x_28_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_divByZero_elim___redArg(lean_object* v_t_29_, lean_object* v_divByZero_30_){
_start:
{
lean_object* v___x_31_; 
v___x_31_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_29_, v_divByZero_30_);
return v___x_31_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_divByZero_elim(lean_object* v_motive_32_, lean_object* v_t_33_, lean_object* v_h_34_, lean_object* v_divByZero_35_){
_start:
{
lean_object* v___x_36_; 
v___x_36_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_33_, v_divByZero_35_);
return v___x_36_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unreachable_elim___redArg(lean_object* v_t_37_, lean_object* v_unreachable_38_){
_start:
{
lean_object* v___x_39_; 
v___x_39_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_37_, v_unreachable_38_);
return v___x_39_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unreachable_elim(lean_object* v_motive_40_, lean_object* v_t_41_, lean_object* v_h_42_, lean_object* v_unreachable_43_){
_start:
{
lean_object* v___x_44_; 
v___x_44_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_41_, v_unreachable_43_);
return v___x_44_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfBounds_elim___redArg(lean_object* v_t_45_, lean_object* v_outOfBounds_46_){
_start:
{
lean_object* v___x_47_; 
v___x_47_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_45_, v_outOfBounds_46_);
return v___x_47_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfBounds_elim(lean_object* v_motive_48_, lean_object* v_t_49_, lean_object* v_h_50_, lean_object* v_outOfBounds_51_){
_start:
{
lean_object* v___x_52_; 
v___x_52_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_49_, v_outOfBounds_51_);
return v___x_52_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim___redArg(lean_object* v_t_53_, lean_object* v_unsupported_54_){
_start:
{
lean_object* v___x_55_; 
v___x_55_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_53_, v_unsupported_54_);
return v___x_55_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim(lean_object* v_motive_56_, lean_object* v_t_57_, lean_object* v_h_58_, lean_object* v_unsupported_59_){
_start:
{
lean_object* v___x_60_; 
v___x_60_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_57_, v_unsupported_59_);
return v___x_60_;
}
}
static lean_object* _init_lp_z__air_ZAir_instReprFault_repr___closed__8(void){
_start:
{
lean_object* v___x_73_; lean_object* v___x_74_; 
v___x_73_ = lean_unsigned_to_nat(2u);
v___x_74_ = lean_nat_to_int(v___x_73_);
return v___x_74_;
}
}
static lean_object* _init_lp_z__air_ZAir_instReprFault_repr___closed__9(void){
_start:
{
lean_object* v___x_75_; lean_object* v___x_76_; 
v___x_75_ = lean_unsigned_to_nat(1u);
v___x_76_ = lean_nat_to_int(v___x_75_);
return v___x_76_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr(lean_object* v_x_83_, lean_object* v_prec_84_){
_start:
{
lean_object* v___y_86_; lean_object* v___y_93_; lean_object* v___y_100_; lean_object* v___y_107_; 
switch(lean_obj_tag(v_x_83_))
{
case 0:
{
lean_object* v___x_113_; uint8_t v___x_114_; 
v___x_113_ = lean_unsigned_to_nat(1024u);
v___x_114_ = lean_nat_dec_le(v___x_113_, v_prec_84_);
if (v___x_114_ == 0)
{
lean_object* v___x_115_; 
v___x_115_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_107_ = v___x_115_;
goto v___jp_106_;
}
else
{
lean_object* v___x_116_; 
v___x_116_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_107_ = v___x_116_;
goto v___jp_106_;
}
}
case 1:
{
lean_object* v___x_117_; uint8_t v___x_118_; 
v___x_117_ = lean_unsigned_to_nat(1024u);
v___x_118_ = lean_nat_dec_le(v___x_117_, v_prec_84_);
if (v___x_118_ == 0)
{
lean_object* v___x_119_; 
v___x_119_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_100_ = v___x_119_;
goto v___jp_99_;
}
else
{
lean_object* v___x_120_; 
v___x_120_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_100_ = v___x_120_;
goto v___jp_99_;
}
}
case 2:
{
lean_object* v___x_121_; uint8_t v___x_122_; 
v___x_121_ = lean_unsigned_to_nat(1024u);
v___x_122_ = lean_nat_dec_le(v___x_121_, v_prec_84_);
if (v___x_122_ == 0)
{
lean_object* v___x_123_; 
v___x_123_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_93_ = v___x_123_;
goto v___jp_92_;
}
else
{
lean_object* v___x_124_; 
v___x_124_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_93_ = v___x_124_;
goto v___jp_92_;
}
}
case 3:
{
lean_object* v___x_125_; uint8_t v___x_126_; 
v___x_125_ = lean_unsigned_to_nat(1024u);
v___x_126_ = lean_nat_dec_le(v___x_125_, v_prec_84_);
if (v___x_126_ == 0)
{
lean_object* v___x_127_; 
v___x_127_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_86_ = v___x_127_;
goto v___jp_85_;
}
else
{
lean_object* v___x_128_; 
v___x_128_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_86_ = v___x_128_;
goto v___jp_85_;
}
}
default: 
{
lean_object* v_tag_129_; lean_object* v___x_131_; uint8_t v_isShared_132_; uint8_t v_isSharedCheck_149_; 
v_tag_129_ = lean_ctor_get(v_x_83_, 0);
v_isSharedCheck_149_ = !lean_is_exclusive(v_x_83_);
if (v_isSharedCheck_149_ == 0)
{
v___x_131_ = v_x_83_;
v_isShared_132_ = v_isSharedCheck_149_;
goto v_resetjp_130_;
}
else
{
lean_inc(v_tag_129_);
lean_dec(v_x_83_);
v___x_131_ = lean_box(0);
v_isShared_132_ = v_isSharedCheck_149_;
goto v_resetjp_130_;
}
v_resetjp_130_:
{
lean_object* v___y_134_; lean_object* v___x_145_; uint8_t v___x_146_; 
v___x_145_ = lean_unsigned_to_nat(1024u);
v___x_146_ = lean_nat_dec_le(v___x_145_, v_prec_84_);
if (v___x_146_ == 0)
{
lean_object* v___x_147_; 
v___x_147_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_134_ = v___x_147_;
goto v___jp_133_;
}
else
{
lean_object* v___x_148_; 
v___x_148_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_134_ = v___x_148_;
goto v___jp_133_;
}
v___jp_133_:
{
lean_object* v___x_135_; lean_object* v___x_136_; lean_object* v___x_138_; 
v___x_135_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__12));
v___x_136_ = l_String_quote(v_tag_129_);
if (v_isShared_132_ == 0)
{
lean_ctor_set_tag(v___x_131_, 3);
lean_ctor_set(v___x_131_, 0, v___x_136_);
v___x_138_ = v___x_131_;
goto v_reusejp_137_;
}
else
{
lean_object* v_reuseFailAlloc_144_; 
v_reuseFailAlloc_144_ = lean_alloc_ctor(3, 1, 0);
lean_ctor_set(v_reuseFailAlloc_144_, 0, v___x_136_);
v___x_138_ = v_reuseFailAlloc_144_;
goto v_reusejp_137_;
}
v_reusejp_137_:
{
lean_object* v___x_139_; lean_object* v___x_140_; uint8_t v___x_141_; lean_object* v___x_142_; lean_object* v___x_143_; 
v___x_139_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_139_, 0, v___x_135_);
lean_ctor_set(v___x_139_, 1, v___x_138_);
lean_inc(v___y_134_);
v___x_140_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_140_, 0, v___y_134_);
lean_ctor_set(v___x_140_, 1, v___x_139_);
v___x_141_ = 0;
v___x_142_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_142_, 0, v___x_140_);
lean_ctor_set_uint8(v___x_142_, sizeof(void*)*1, v___x_141_);
v___x_143_ = l_Repr_addAppParen(v___x_142_, v_prec_84_);
return v___x_143_;
}
}
}
}
}
v___jp_85_:
{
lean_object* v___x_87_; lean_object* v___x_88_; uint8_t v___x_89_; lean_object* v___x_90_; lean_object* v___x_91_; 
v___x_87_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__1));
lean_inc(v___y_86_);
v___x_88_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_88_, 0, v___y_86_);
lean_ctor_set(v___x_88_, 1, v___x_87_);
v___x_89_ = 0;
v___x_90_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_90_, 0, v___x_88_);
lean_ctor_set_uint8(v___x_90_, sizeof(void*)*1, v___x_89_);
v___x_91_ = l_Repr_addAppParen(v___x_90_, v_prec_84_);
return v___x_91_;
}
v___jp_92_:
{
lean_object* v___x_94_; lean_object* v___x_95_; uint8_t v___x_96_; lean_object* v___x_97_; lean_object* v___x_98_; 
v___x_94_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__3));
lean_inc(v___y_93_);
v___x_95_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_95_, 0, v___y_93_);
lean_ctor_set(v___x_95_, 1, v___x_94_);
v___x_96_ = 0;
v___x_97_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_97_, 0, v___x_95_);
lean_ctor_set_uint8(v___x_97_, sizeof(void*)*1, v___x_96_);
v___x_98_ = l_Repr_addAppParen(v___x_97_, v_prec_84_);
return v___x_98_;
}
v___jp_99_:
{
lean_object* v___x_101_; lean_object* v___x_102_; uint8_t v___x_103_; lean_object* v___x_104_; lean_object* v___x_105_; 
v___x_101_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__5));
lean_inc(v___y_100_);
v___x_102_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_102_, 0, v___y_100_);
lean_ctor_set(v___x_102_, 1, v___x_101_);
v___x_103_ = 0;
v___x_104_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_104_, 0, v___x_102_);
lean_ctor_set_uint8(v___x_104_, sizeof(void*)*1, v___x_103_);
v___x_105_ = l_Repr_addAppParen(v___x_104_, v_prec_84_);
return v___x_105_;
}
v___jp_106_:
{
lean_object* v___x_108_; lean_object* v___x_109_; uint8_t v___x_110_; lean_object* v___x_111_; lean_object* v___x_112_; 
v___x_108_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__7));
lean_inc(v___y_107_);
v___x_109_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_109_, 0, v___y_107_);
lean_ctor_set(v___x_109_, 1, v___x_108_);
v___x_110_ = 0;
v___x_111_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_111_, 0, v___x_109_);
lean_ctor_set_uint8(v___x_111_, sizeof(void*)*1, v___x_110_);
v___x_112_ = l_Repr_addAppParen(v___x_111_, v_prec_84_);
return v___x_112_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr___boxed(lean_object* v_x_150_, lean_object* v_prec_151_){
_start:
{
lean_object* v_res_152_; 
v_res_152_ = lp_z__air_ZAir_instReprFault_repr(v_x_150_, v_prec_151_);
lean_dec(v_prec_151_);
return v_res_152_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqFault_beq(lean_object* v_x_155_, lean_object* v_x_156_){
_start:
{
switch(lean_obj_tag(v_x_155_))
{
case 0:
{
if (lean_obj_tag(v_x_156_) == 0)
{
uint8_t v___x_157_; 
v___x_157_ = 1;
return v___x_157_;
}
else
{
uint8_t v___x_158_; 
v___x_158_ = 0;
return v___x_158_;
}
}
case 1:
{
if (lean_obj_tag(v_x_156_) == 1)
{
uint8_t v___x_159_; 
v___x_159_ = 1;
return v___x_159_;
}
else
{
uint8_t v___x_160_; 
v___x_160_ = 0;
return v___x_160_;
}
}
case 2:
{
if (lean_obj_tag(v_x_156_) == 2)
{
uint8_t v___x_161_; 
v___x_161_ = 1;
return v___x_161_;
}
else
{
uint8_t v___x_162_; 
v___x_162_ = 0;
return v___x_162_;
}
}
case 3:
{
if (lean_obj_tag(v_x_156_) == 3)
{
uint8_t v___x_163_; 
v___x_163_ = 1;
return v___x_163_;
}
else
{
uint8_t v___x_164_; 
v___x_164_ = 0;
return v___x_164_;
}
}
default: 
{
if (lean_obj_tag(v_x_156_) == 4)
{
lean_object* v_tag_165_; lean_object* v_tag_166_; uint8_t v___x_167_; 
v_tag_165_ = lean_ctor_get(v_x_155_, 0);
v_tag_166_ = lean_ctor_get(v_x_156_, 0);
v___x_167_ = lean_string_dec_eq(v_tag_165_, v_tag_166_);
return v___x_167_;
}
else
{
uint8_t v___x_168_; 
v___x_168_ = 0;
return v___x_168_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqFault_beq___boxed(lean_object* v_x_169_, lean_object* v_x_170_){
_start:
{
uint8_t v_res_171_; lean_object* v_r_172_; 
v_res_171_ = lp_z__air_ZAir_instBEqFault_beq(v_x_169_, v_x_170_);
lean_dec(v_x_170_);
lean_dec(v_x_169_);
v_r_172_ = lean_box(v_res_171_);
return v_r_172_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault_decEq(lean_object* v_x_175_, lean_object* v_x_176_){
_start:
{
switch(lean_obj_tag(v_x_175_))
{
case 0:
{
if (lean_obj_tag(v_x_176_) == 0)
{
uint8_t v___x_177_; 
v___x_177_ = 1;
return v___x_177_;
}
else
{
uint8_t v___x_178_; 
v___x_178_ = 0;
return v___x_178_;
}
}
case 1:
{
if (lean_obj_tag(v_x_176_) == 1)
{
uint8_t v___x_179_; 
v___x_179_ = 1;
return v___x_179_;
}
else
{
uint8_t v___x_180_; 
v___x_180_ = 0;
return v___x_180_;
}
}
case 2:
{
if (lean_obj_tag(v_x_176_) == 2)
{
uint8_t v___x_181_; 
v___x_181_ = 1;
return v___x_181_;
}
else
{
uint8_t v___x_182_; 
v___x_182_ = 0;
return v___x_182_;
}
}
case 3:
{
if (lean_obj_tag(v_x_176_) == 3)
{
uint8_t v___x_183_; 
v___x_183_ = 1;
return v___x_183_;
}
else
{
uint8_t v___x_184_; 
v___x_184_ = 0;
return v___x_184_;
}
}
default: 
{
if (lean_obj_tag(v_x_176_) == 4)
{
lean_object* v_tag_185_; lean_object* v_tag_186_; uint8_t v___x_187_; 
v_tag_185_ = lean_ctor_get(v_x_175_, 0);
v_tag_186_ = lean_ctor_get(v_x_176_, 0);
v___x_187_ = lean_string_dec_eq(v_tag_185_, v_tag_186_);
return v___x_187_;
}
else
{
uint8_t v___x_188_; 
v___x_188_ = 0;
return v___x_188_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault_decEq___boxed(lean_object* v_x_189_, lean_object* v_x_190_){
_start:
{
uint8_t v_res_191_; lean_object* v_r_192_; 
v_res_191_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_x_189_, v_x_190_);
lean_dec(v_x_190_);
lean_dec(v_x_189_);
v_r_192_ = lean_box(v_res_191_);
return v_r_192_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault(lean_object* v_x_193_, lean_object* v_x_194_){
_start:
{
uint8_t v___x_195_; 
v___x_195_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_x_193_, v_x_194_);
return v___x_195_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault___boxed(lean_object* v_x_196_, lean_object* v_x_197_){
_start:
{
uint8_t v_res_198_; lean_object* v_r_199_; 
v_res_198_ = lp_z__air_ZAir_instDecidableEqFault(v_x_196_, v_x_197_);
lean_dec(v_x_197_);
lean_dec(v_x_196_);
v_r_199_ = lean_box(v_res_198_);
return v_r_199_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg(lean_object* v_x_200_){
_start:
{
lean_object* v___x_201_; 
v___x_201_ = lean_obj_tag_nat(v_x_200_);
return v___x_201_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg___boxed(lean_object* v_x_202_){
_start:
{
lean_object* v_res_203_; 
v_res_203_ = lp_z__air_ZAir_Result_ctorIdx___impl___redArg(v_x_202_);
lean_dec_ref(v_x_202_);
return v_res_203_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl(lean_object* v_00_u03b1_204_, lean_object* v_x_205_){
_start:
{
lean_object* v___x_206_; 
v___x_206_ = lean_obj_tag_nat(v_x_205_);
return v___x_206_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___boxed(lean_object* v_00_u03b1_207_, lean_object* v_x_208_){
_start:
{
lean_object* v_res_209_; 
v_res_209_ = lp_z__air_ZAir_Result_ctorIdx___impl(v_00_u03b1_207_, v_x_208_);
lean_dec_ref(v_x_208_);
return v_res_209_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___redArg(lean_object* v_t_210_, lean_object* v_k_211_){
_start:
{
lean_object* v_val_212_; lean_object* v___x_213_; 
v_val_212_ = lean_ctor_get(v_t_210_, 0);
lean_inc(v_val_212_);
lean_dec_ref(v_t_210_);
v___x_213_ = lean_apply_1(v_k_211_, v_val_212_);
return v___x_213_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim(lean_object* v_00_u03b1_214_, lean_object* v_motive_215_, lean_object* v_ctorIdx_216_, lean_object* v_t_217_, lean_object* v_h_218_, lean_object* v_k_219_){
_start:
{
lean_object* v___x_220_; 
v___x_220_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_217_, v_k_219_);
return v___x_220_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___boxed(lean_object* v_00_u03b1_221_, lean_object* v_motive_222_, lean_object* v_ctorIdx_223_, lean_object* v_t_224_, lean_object* v_h_225_, lean_object* v_k_226_){
_start:
{
lean_object* v_res_227_; 
v_res_227_ = lp_z__air_ZAir_Result_ctorElim(v_00_u03b1_221_, v_motive_222_, v_ctorIdx_223_, v_t_224_, v_h_225_, v_k_226_);
lean_dec(v_ctorIdx_223_);
return v_res_227_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim___redArg(lean_object* v_t_228_, lean_object* v_ok_229_){
_start:
{
lean_object* v___x_230_; 
v___x_230_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_228_, v_ok_229_);
return v___x_230_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim(lean_object* v_00_u03b1_231_, lean_object* v_motive_232_, lean_object* v_t_233_, lean_object* v_h_234_, lean_object* v_ok_235_){
_start:
{
lean_object* v___x_236_; 
v___x_236_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_233_, v_ok_235_);
return v___x_236_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim___redArg(lean_object* v_t_237_, lean_object* v_fault_238_){
_start:
{
lean_object* v___x_239_; 
v___x_239_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_237_, v_fault_238_);
return v___x_239_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim(lean_object* v_00_u03b1_240_, lean_object* v_motive_241_, lean_object* v_t_242_, lean_object* v_h_243_, lean_object* v_fault_244_){
_start:
{
lean_object* v___x_245_; 
v___x_245_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_242_, v_fault_244_);
return v___x_245_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg(lean_object* v_inst_258_, lean_object* v_x_259_, lean_object* v_prec_260_){
_start:
{
if (lean_obj_tag(v_x_259_) == 0)
{
lean_object* v_val_261_; lean_object* v___y_263_; lean_object* v___x_272_; uint8_t v___x_273_; 
v_val_261_ = lean_ctor_get(v_x_259_, 0);
lean_inc(v_val_261_);
lean_dec_ref_known(v_x_259_, 1);
v___x_272_ = lean_unsigned_to_nat(1024u);
v___x_273_ = lean_nat_dec_le(v___x_272_, v_prec_260_);
if (v___x_273_ == 0)
{
lean_object* v___x_274_; 
v___x_274_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_263_ = v___x_274_;
goto v___jp_262_;
}
else
{
lean_object* v___x_275_; 
v___x_275_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_263_ = v___x_275_;
goto v___jp_262_;
}
v___jp_262_:
{
lean_object* v___x_264_; lean_object* v___x_265_; lean_object* v___x_266_; lean_object* v___x_267_; lean_object* v___x_268_; uint8_t v___x_269_; lean_object* v___x_270_; lean_object* v___x_271_; 
v___x_264_ = ((lean_object*)(lp_z__air_ZAir_instReprResult_repr___redArg___closed__2));
v___x_265_ = lean_unsigned_to_nat(1024u);
v___x_266_ = lean_apply_2(v_inst_258_, v_val_261_, v___x_265_);
v___x_267_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_267_, 0, v___x_264_);
lean_ctor_set(v___x_267_, 1, v___x_266_);
lean_inc(v___y_263_);
v___x_268_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_268_, 0, v___y_263_);
lean_ctor_set(v___x_268_, 1, v___x_267_);
v___x_269_ = 0;
v___x_270_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_270_, 0, v___x_268_);
lean_ctor_set_uint8(v___x_270_, sizeof(void*)*1, v___x_269_);
v___x_271_ = l_Repr_addAppParen(v___x_270_, v_prec_260_);
return v___x_271_;
}
}
else
{
lean_object* v_f_276_; lean_object* v___y_278_; lean_object* v___x_287_; uint8_t v___x_288_; 
lean_dec_ref(v_inst_258_);
v_f_276_ = lean_ctor_get(v_x_259_, 0);
lean_inc(v_f_276_);
lean_dec_ref_known(v_x_259_, 1);
v___x_287_ = lean_unsigned_to_nat(1024u);
v___x_288_ = lean_nat_dec_le(v___x_287_, v_prec_260_);
if (v___x_288_ == 0)
{
lean_object* v___x_289_; 
v___x_289_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___y_278_ = v___x_289_;
goto v___jp_277_;
}
else
{
lean_object* v___x_290_; 
v___x_290_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__9, &lp_z__air_ZAir_instReprFault_repr___closed__9_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__9);
v___y_278_ = v___x_290_;
goto v___jp_277_;
}
v___jp_277_:
{
lean_object* v___x_279_; lean_object* v___x_280_; lean_object* v___x_281_; lean_object* v___x_282_; lean_object* v___x_283_; uint8_t v___x_284_; lean_object* v___x_285_; lean_object* v___x_286_; 
v___x_279_ = ((lean_object*)(lp_z__air_ZAir_instReprResult_repr___redArg___closed__5));
v___x_280_ = lean_unsigned_to_nat(1024u);
v___x_281_ = lp_z__air_ZAir_instReprFault_repr(v_f_276_, v___x_280_);
v___x_282_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_282_, 0, v___x_279_);
lean_ctor_set(v___x_282_, 1, v___x_281_);
lean_inc(v___y_278_);
v___x_283_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_283_, 0, v___y_278_);
lean_ctor_set(v___x_283_, 1, v___x_282_);
v___x_284_ = 0;
v___x_285_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_285_, 0, v___x_283_);
lean_ctor_set_uint8(v___x_285_, sizeof(void*)*1, v___x_284_);
v___x_286_ = l_Repr_addAppParen(v___x_285_, v_prec_260_);
return v___x_286_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___boxed(lean_object* v_inst_291_, lean_object* v_x_292_, lean_object* v_prec_293_){
_start:
{
lean_object* v_res_294_; 
v_res_294_ = lp_z__air_ZAir_instReprResult_repr___redArg(v_inst_291_, v_x_292_, v_prec_293_);
lean_dec(v_prec_293_);
return v_res_294_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr(lean_object* v_00_u03b1_295_, lean_object* v_inst_296_, lean_object* v_x_297_, lean_object* v_prec_298_){
_start:
{
lean_object* v___x_299_; 
v___x_299_ = lp_z__air_ZAir_instReprResult_repr___redArg(v_inst_296_, v_x_297_, v_prec_298_);
return v___x_299_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___boxed(lean_object* v_00_u03b1_300_, lean_object* v_inst_301_, lean_object* v_x_302_, lean_object* v_prec_303_){
_start:
{
lean_object* v_res_304_; 
v_res_304_ = lp_z__air_ZAir_instReprResult_repr(v_00_u03b1_300_, v_inst_301_, v_x_302_, v_prec_303_);
lean_dec(v_prec_303_);
return v_res_304_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult___redArg(lean_object* v_inst_305_){
_start:
{
lean_object* v___x_306_; 
v___x_306_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprResult_repr___boxed), 4, 2);
lean_closure_set(v___x_306_, 0, lean_box(0));
lean_closure_set(v___x_306_, 1, v_inst_305_);
return v___x_306_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult(lean_object* v_00_u03b1_307_, lean_object* v_inst_308_){
_start:
{
lean_object* v___x_309_; 
v___x_309_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprResult_repr___boxed), 4, 2);
lean_closure_set(v___x_309_, 0, lean_box(0));
lean_closure_set(v___x_309_, 1, v_inst_308_);
return v___x_309_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq___redArg(lean_object* v_inst_310_, lean_object* v_x_311_, lean_object* v_x_312_){
_start:
{
if (lean_obj_tag(v_x_311_) == 0)
{
if (lean_obj_tag(v_x_312_) == 0)
{
lean_object* v_val_313_; lean_object* v_val_314_; lean_object* v___x_315_; uint8_t v___x_316_; 
v_val_313_ = lean_ctor_get(v_x_311_, 0);
lean_inc(v_val_313_);
lean_dec_ref_known(v_x_311_, 1);
v_val_314_ = lean_ctor_get(v_x_312_, 0);
lean_inc(v_val_314_);
lean_dec_ref_known(v_x_312_, 1);
v___x_315_ = lean_apply_2(v_inst_310_, v_val_313_, v_val_314_);
v___x_316_ = lean_unbox(v___x_315_);
return v___x_316_;
}
else
{
uint8_t v___x_317_; 
lean_dec_ref_known(v_x_311_, 1);
lean_dec_ref(v_x_312_);
lean_dec_ref(v_inst_310_);
v___x_317_ = 0;
return v___x_317_;
}
}
else
{
lean_dec_ref(v_inst_310_);
if (lean_obj_tag(v_x_312_) == 1)
{
lean_object* v_f_318_; lean_object* v_f_319_; uint8_t v___x_320_; 
v_f_318_ = lean_ctor_get(v_x_311_, 0);
lean_inc(v_f_318_);
lean_dec_ref_known(v_x_311_, 1);
v_f_319_ = lean_ctor_get(v_x_312_, 0);
lean_inc(v_f_319_);
lean_dec_ref_known(v_x_312_, 1);
v___x_320_ = lp_z__air_ZAir_instBEqFault_beq(v_f_318_, v_f_319_);
lean_dec(v_f_319_);
lean_dec(v_f_318_);
return v___x_320_;
}
else
{
uint8_t v___x_321_; 
lean_dec_ref_known(v_x_311_, 1);
lean_dec_ref(v_x_312_);
v___x_321_ = 0;
return v___x_321_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___redArg___boxed(lean_object* v_inst_322_, lean_object* v_x_323_, lean_object* v_x_324_){
_start:
{
uint8_t v_res_325_; lean_object* v_r_326_; 
v_res_325_ = lp_z__air_ZAir_instBEqResult_beq___redArg(v_inst_322_, v_x_323_, v_x_324_);
v_r_326_ = lean_box(v_res_325_);
return v_r_326_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq(lean_object* v_00_u03b1_327_, lean_object* v_inst_328_, lean_object* v_x_329_, lean_object* v_x_330_){
_start:
{
uint8_t v___x_331_; 
v___x_331_ = lp_z__air_ZAir_instBEqResult_beq___redArg(v_inst_328_, v_x_329_, v_x_330_);
return v___x_331_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___boxed(lean_object* v_00_u03b1_332_, lean_object* v_inst_333_, lean_object* v_x_334_, lean_object* v_x_335_){
_start:
{
uint8_t v_res_336_; lean_object* v_r_337_; 
v_res_336_ = lp_z__air_ZAir_instBEqResult_beq(v_00_u03b1_332_, v_inst_333_, v_x_334_, v_x_335_);
v_r_337_ = lean_box(v_res_336_);
return v_r_337_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult___redArg(lean_object* v_inst_338_){
_start:
{
lean_object* v___x_339_; 
v___x_339_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqResult_beq___boxed), 4, 2);
lean_closure_set(v___x_339_, 0, lean_box(0));
lean_closure_set(v___x_339_, 1, v_inst_338_);
return v___x_339_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult(lean_object* v_00_u03b1_340_, lean_object* v_inst_341_){
_start:
{
lean_object* v___x_342_; 
v___x_342_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqResult_beq___boxed), 4, 2);
lean_closure_set(v___x_342_, 0, lean_box(0));
lean_closure_set(v___x_342_, 1, v_inst_341_);
return v___x_342_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(lean_object* v_inst_343_, lean_object* v_x_344_, lean_object* v_x_345_){
_start:
{
if (lean_obj_tag(v_x_344_) == 0)
{
if (lean_obj_tag(v_x_345_) == 0)
{
lean_object* v_val_346_; lean_object* v_val_347_; lean_object* v___x_348_; uint8_t v___x_349_; 
v_val_346_ = lean_ctor_get(v_x_344_, 0);
lean_inc(v_val_346_);
lean_dec_ref_known(v_x_344_, 1);
v_val_347_ = lean_ctor_get(v_x_345_, 0);
lean_inc(v_val_347_);
lean_dec_ref_known(v_x_345_, 1);
v___x_348_ = lean_apply_2(v_inst_343_, v_val_346_, v_val_347_);
v___x_349_ = lean_unbox(v___x_348_);
return v___x_349_;
}
else
{
uint8_t v___x_350_; 
lean_dec_ref_known(v_x_345_, 1);
lean_dec_ref_known(v_x_344_, 1);
lean_dec_ref(v_inst_343_);
v___x_350_ = 0;
return v___x_350_;
}
}
else
{
lean_dec_ref(v_inst_343_);
if (lean_obj_tag(v_x_345_) == 0)
{
uint8_t v___x_351_; 
lean_dec_ref_known(v_x_345_, 1);
lean_dec_ref_known(v_x_344_, 1);
v___x_351_ = 0;
return v___x_351_;
}
else
{
lean_object* v_f_352_; lean_object* v_f_353_; uint8_t v___x_354_; 
v_f_352_ = lean_ctor_get(v_x_344_, 0);
lean_inc(v_f_352_);
lean_dec_ref_known(v_x_344_, 1);
v_f_353_ = lean_ctor_get(v_x_345_, 0);
lean_inc(v_f_353_);
lean_dec_ref_known(v_x_345_, 1);
v___x_354_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_f_352_, v_f_353_);
lean_dec(v_f_353_);
lean_dec(v_f_352_);
return v___x_354_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___redArg___boxed(lean_object* v_inst_355_, lean_object* v_x_356_, lean_object* v_x_357_){
_start:
{
uint8_t v_res_358_; lean_object* v_r_359_; 
v_res_358_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_355_, v_x_356_, v_x_357_);
v_r_359_ = lean_box(v_res_358_);
return v_r_359_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq(lean_object* v_00_u03b1_360_, lean_object* v_inst_361_, lean_object* v_x_362_, lean_object* v_x_363_){
_start:
{
uint8_t v___x_364_; 
v___x_364_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_361_, v_x_362_, v_x_363_);
return v___x_364_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___boxed(lean_object* v_00_u03b1_365_, lean_object* v_inst_366_, lean_object* v_x_367_, lean_object* v_x_368_){
_start:
{
uint8_t v_res_369_; lean_object* v_r_370_; 
v_res_369_ = lp_z__air_ZAir_instDecidableEqResult_decEq(v_00_u03b1_365_, v_inst_366_, v_x_367_, v_x_368_);
v_r_370_ = lean_box(v_res_369_);
return v_r_370_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult___redArg(lean_object* v_inst_371_, lean_object* v_x_372_, lean_object* v_x_373_){
_start:
{
uint8_t v___x_374_; 
v___x_374_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_371_, v_x_372_, v_x_373_);
return v___x_374_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___redArg___boxed(lean_object* v_inst_375_, lean_object* v_x_376_, lean_object* v_x_377_){
_start:
{
uint8_t v_res_378_; lean_object* v_r_379_; 
v_res_378_ = lp_z__air_ZAir_instDecidableEqResult___redArg(v_inst_375_, v_x_376_, v_x_377_);
v_r_379_ = lean_box(v_res_378_);
return v_r_379_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult(lean_object* v_00_u03b1_380_, lean_object* v_inst_381_, lean_object* v_x_382_, lean_object* v_x_383_){
_start:
{
uint8_t v___x_384_; 
v___x_384_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_381_, v_x_382_, v_x_383_);
return v___x_384_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___boxed(lean_object* v_00_u03b1_385_, lean_object* v_inst_386_, lean_object* v_x_387_, lean_object* v_x_388_){
_start:
{
uint8_t v_res_389_; lean_object* v_r_390_; 
v_res_389_ = lp_z__air_ZAir_instDecidableEqResult(v_00_u03b1_385_, v_inst_386_, v_x_387_, v_x_388_);
v_r_390_ = lean_box(v_res_389_);
return v_r_390_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__0(lean_object* v_00_u03b1_391_, lean_object* v_00_u03b2_392_, lean_object* v_f_393_, lean_object* v_x_394_){
_start:
{
if (lean_obj_tag(v_x_394_) == 0)
{
lean_object* v_val_395_; lean_object* v___x_397_; uint8_t v_isShared_398_; uint8_t v_isSharedCheck_403_; 
v_val_395_ = lean_ctor_get(v_x_394_, 0);
v_isSharedCheck_403_ = !lean_is_exclusive(v_x_394_);
if (v_isSharedCheck_403_ == 0)
{
v___x_397_ = v_x_394_;
v_isShared_398_ = v_isSharedCheck_403_;
goto v_resetjp_396_;
}
else
{
lean_inc(v_val_395_);
lean_dec(v_x_394_);
v___x_397_ = lean_box(0);
v_isShared_398_ = v_isSharedCheck_403_;
goto v_resetjp_396_;
}
v_resetjp_396_:
{
lean_object* v___x_399_; lean_object* v___x_401_; 
v___x_399_ = lean_apply_1(v_f_393_, v_val_395_);
if (v_isShared_398_ == 0)
{
lean_ctor_set(v___x_397_, 0, v___x_399_);
v___x_401_ = v___x_397_;
goto v_reusejp_400_;
}
else
{
lean_object* v_reuseFailAlloc_402_; 
v_reuseFailAlloc_402_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_402_, 0, v___x_399_);
v___x_401_ = v_reuseFailAlloc_402_;
goto v_reusejp_400_;
}
v_reusejp_400_:
{
return v___x_401_;
}
}
}
else
{
lean_object* v_f_404_; lean_object* v___x_406_; uint8_t v_isShared_407_; uint8_t v_isSharedCheck_411_; 
lean_dec(v_f_393_);
v_f_404_ = lean_ctor_get(v_x_394_, 0);
v_isSharedCheck_411_ = !lean_is_exclusive(v_x_394_);
if (v_isSharedCheck_411_ == 0)
{
v___x_406_ = v_x_394_;
v_isShared_407_ = v_isSharedCheck_411_;
goto v_resetjp_405_;
}
else
{
lean_inc(v_f_404_);
lean_dec(v_x_394_);
v___x_406_ = lean_box(0);
v_isShared_407_ = v_isSharedCheck_411_;
goto v_resetjp_405_;
}
v_resetjp_405_:
{
lean_object* v___x_409_; 
if (v_isShared_407_ == 0)
{
v___x_409_ = v___x_406_;
goto v_reusejp_408_;
}
else
{
lean_object* v_reuseFailAlloc_410_; 
v_reuseFailAlloc_410_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_410_, 0, v_f_404_);
v___x_409_ = v_reuseFailAlloc_410_;
goto v_reusejp_408_;
}
v_reusejp_408_:
{
return v___x_409_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__1(lean_object* v_00_u03b1_412_, lean_object* v_00_u03b2_413_, lean_object* v___y_414_, lean_object* v___y_415_){
_start:
{
if (lean_obj_tag(v___y_415_) == 0)
{
lean_object* v___x_417_; uint8_t v_isShared_418_; uint8_t v_isSharedCheck_422_; 
v_isSharedCheck_422_ = !lean_is_exclusive(v___y_415_);
if (v_isSharedCheck_422_ == 0)
{
lean_object* v_unused_423_; 
v_unused_423_ = lean_ctor_get(v___y_415_, 0);
lean_dec(v_unused_423_);
v___x_417_ = v___y_415_;
v_isShared_418_ = v_isSharedCheck_422_;
goto v_resetjp_416_;
}
else
{
lean_dec(v___y_415_);
v___x_417_ = lean_box(0);
v_isShared_418_ = v_isSharedCheck_422_;
goto v_resetjp_416_;
}
v_resetjp_416_:
{
lean_object* v___x_420_; 
if (v_isShared_418_ == 0)
{
lean_ctor_set(v___x_417_, 0, v___y_414_);
v___x_420_ = v___x_417_;
goto v_reusejp_419_;
}
else
{
lean_object* v_reuseFailAlloc_421_; 
v_reuseFailAlloc_421_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_421_, 0, v___y_414_);
v___x_420_ = v_reuseFailAlloc_421_;
goto v_reusejp_419_;
}
v_reusejp_419_:
{
return v___x_420_;
}
}
}
else
{
lean_object* v_f_424_; lean_object* v___x_426_; uint8_t v_isShared_427_; uint8_t v_isSharedCheck_431_; 
lean_dec(v___y_414_);
v_f_424_ = lean_ctor_get(v___y_415_, 0);
v_isSharedCheck_431_ = !lean_is_exclusive(v___y_415_);
if (v_isSharedCheck_431_ == 0)
{
v___x_426_ = v___y_415_;
v_isShared_427_ = v_isSharedCheck_431_;
goto v_resetjp_425_;
}
else
{
lean_inc(v_f_424_);
lean_dec(v___y_415_);
v___x_426_ = lean_box(0);
v_isShared_427_ = v_isSharedCheck_431_;
goto v_resetjp_425_;
}
v_resetjp_425_:
{
lean_object* v___x_429_; 
if (v_isShared_427_ == 0)
{
v___x_429_ = v___x_426_;
goto v_reusejp_428_;
}
else
{
lean_object* v_reuseFailAlloc_430_; 
v_reuseFailAlloc_430_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_430_, 0, v_f_424_);
v___x_429_ = v_reuseFailAlloc_430_;
goto v_reusejp_428_;
}
v_reusejp_428_:
{
return v___x_429_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__2(lean_object* v_00_u03b1_432_, lean_object* v___y_433_){
_start:
{
lean_object* v___x_434_; 
v___x_434_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_434_, 0, v___y_433_);
return v___x_434_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__3(lean_object* v_00_u03b1_435_, lean_object* v_00_u03b2_436_, lean_object* v_r_437_, lean_object* v_k_438_){
_start:
{
if (lean_obj_tag(v_r_437_) == 0)
{
lean_object* v_val_439_; lean_object* v___x_440_; 
v_val_439_ = lean_ctor_get(v_r_437_, 0);
lean_inc(v_val_439_);
lean_dec_ref_known(v_r_437_, 1);
v___x_440_ = lean_apply_1(v_k_438_, v_val_439_);
return v___x_440_;
}
else
{
lean_object* v_f_441_; lean_object* v___x_443_; uint8_t v_isShared_444_; uint8_t v_isSharedCheck_448_; 
lean_dec_ref(v_k_438_);
v_f_441_ = lean_ctor_get(v_r_437_, 0);
v_isSharedCheck_448_ = !lean_is_exclusive(v_r_437_);
if (v_isSharedCheck_448_ == 0)
{
v___x_443_ = v_r_437_;
v_isShared_444_ = v_isSharedCheck_448_;
goto v_resetjp_442_;
}
else
{
lean_inc(v_f_441_);
lean_dec(v_r_437_);
v___x_443_ = lean_box(0);
v_isShared_444_ = v_isSharedCheck_448_;
goto v_resetjp_442_;
}
v_resetjp_442_:
{
lean_object* v___x_446_; 
if (v_isShared_444_ == 0)
{
v___x_446_ = v___x_443_;
goto v_reusejp_445_;
}
else
{
lean_object* v_reuseFailAlloc_447_; 
v_reuseFailAlloc_447_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_447_, 0, v_f_441_);
v___x_446_ = v_reuseFailAlloc_447_;
goto v_reusejp_445_;
}
v_reusejp_445_:
{
return v___x_446_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__4(lean_object* v___y_449_){
_start:
{
lean_object* v___x_450_; 
v___x_450_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_450_, 0, v___y_449_);
return v___x_450_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__5(lean_object* v_x_451_, lean_object* v___f_452_, lean_object* v___f_453_, lean_object* v_y_454_){
_start:
{
lean_object* v___x_455_; lean_object* v___x_456_; lean_object* v___x_457_; lean_object* v___x_458_; 
v___x_455_ = lean_box(0);
v___x_456_ = lean_apply_1(v_x_451_, v___x_455_);
v___x_457_ = lean_alloc_closure((void*)(l_Function_comp), 6, 5);
lean_closure_set(v___x_457_, 0, lean_box(0));
lean_closure_set(v___x_457_, 1, lean_box(0));
lean_closure_set(v___x_457_, 2, lean_box(0));
lean_closure_set(v___x_457_, 3, v___f_452_);
lean_closure_set(v___x_457_, 4, v_y_454_);
v___x_458_ = lean_apply_4(v___f_453_, lean_box(0), lean_box(0), v___x_456_, v___x_457_);
return v___x_458_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__6(lean_object* v___f_459_, lean_object* v___f_460_, lean_object* v_00_u03b1_461_, lean_object* v_00_u03b2_462_, lean_object* v_f_463_, lean_object* v_x_464_){
_start:
{
lean_object* v___f_465_; lean_object* v___x_466_; 
lean_inc_ref(v___f_460_);
v___f_465_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__5), 4, 3);
lean_closure_set(v___f_465_, 0, v_x_464_);
lean_closure_set(v___f_465_, 1, v___f_459_);
lean_closure_set(v___f_465_, 2, v___f_460_);
v___x_466_ = lean_apply_4(v___f_460_, lean_box(0), lean_box(0), v_f_463_, v___f_465_);
return v___x_466_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8(lean_object* v_a_467_, lean_object* v_x_468_){
_start:
{
lean_object* v___x_469_; 
v___x_469_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_469_, 0, v_a_467_);
return v___x_469_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8___boxed(lean_object* v_a_470_, lean_object* v_x_471_){
_start:
{
lean_object* v_res_472_; 
v_res_472_ = lp_z__air_ZAir_instMonadResult___lam__8(v_a_470_, v_x_471_);
lean_dec(v_x_471_);
return v_res_472_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__7(lean_object* v_y_473_, lean_object* v___f_474_, lean_object* v_a_475_){
_start:
{
lean_object* v___f_476_; lean_object* v___x_477_; lean_object* v___x_478_; lean_object* v___x_479_; 
v___f_476_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__8___boxed), 2, 1);
lean_closure_set(v___f_476_, 0, v_a_475_);
v___x_477_ = lean_box(0);
v___x_478_ = lean_apply_1(v_y_473_, v___x_477_);
v___x_479_ = lean_apply_4(v___f_474_, lean_box(0), lean_box(0), v___x_478_, v___f_476_);
return v___x_479_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__9(lean_object* v___f_480_, lean_object* v_00_u03b1_481_, lean_object* v_00_u03b2_482_, lean_object* v_x_483_, lean_object* v_y_484_){
_start:
{
lean_object* v___f_485_; lean_object* v___x_486_; 
lean_inc_ref(v___f_480_);
v___f_485_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__7), 3, 2);
lean_closure_set(v___f_485_, 0, v_y_484_);
lean_closure_set(v___f_485_, 1, v___f_480_);
v___x_486_ = lean_apply_4(v___f_480_, lean_box(0), lean_box(0), v_x_483_, v___f_485_);
return v___x_486_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__10(lean_object* v_00_u03b1_487_, lean_object* v_00_u03b2_488_, lean_object* v_x_489_, lean_object* v_y_490_){
_start:
{
if (lean_obj_tag(v_x_489_) == 0)
{
lean_object* v___x_491_; lean_object* v___x_492_; 
lean_dec_ref_known(v_x_489_, 1);
v___x_491_ = lean_box(0);
v___x_492_ = lean_apply_1(v_y_490_, v___x_491_);
return v___x_492_;
}
else
{
lean_object* v_f_493_; lean_object* v___x_495_; uint8_t v_isShared_496_; uint8_t v_isSharedCheck_500_; 
lean_dec_ref(v_y_490_);
v_f_493_ = lean_ctor_get(v_x_489_, 0);
v_isSharedCheck_500_ = !lean_is_exclusive(v_x_489_);
if (v_isSharedCheck_500_ == 0)
{
v___x_495_ = v_x_489_;
v_isShared_496_ = v_isSharedCheck_500_;
goto v_resetjp_494_;
}
else
{
lean_inc(v_f_493_);
lean_dec(v_x_489_);
v___x_495_ = lean_box(0);
v_isShared_496_ = v_isSharedCheck_500_;
goto v_resetjp_494_;
}
v_resetjp_494_:
{
lean_object* v___x_498_; 
if (v_isShared_496_ == 0)
{
v___x_498_ = v___x_495_;
goto v_reusejp_497_;
}
else
{
lean_object* v_reuseFailAlloc_499_; 
v_reuseFailAlloc_499_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_499_, 0, v_f_493_);
v___x_498_ = v_reuseFailAlloc_499_;
goto v_reusejp_497_;
}
v_reusejp_497_:
{
return v___x_498_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter___redArg(lean_object* v_x_525_, lean_object* v_h__1_526_, lean_object* v_h__2_527_){
_start:
{
if (lean_obj_tag(v_x_525_) == 0)
{
lean_object* v_val_528_; lean_object* v___x_529_; 
lean_dec(v_h__2_527_);
v_val_528_ = lean_ctor_get(v_x_525_, 0);
lean_inc(v_val_528_);
lean_dec_ref_known(v_x_525_, 1);
v___x_529_ = lean_apply_1(v_h__1_526_, v_val_528_);
return v___x_529_;
}
else
{
lean_object* v_f_530_; lean_object* v___x_531_; 
lean_dec(v_h__1_526_);
v_f_530_ = lean_ctor_get(v_x_525_, 0);
lean_inc(v_f_530_);
lean_dec_ref_known(v_x_525_, 1);
v___x_531_ = lean_apply_1(v_h__2_527_, v_f_530_);
return v___x_531_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter(lean_object* v_00_u03b1_532_, lean_object* v_motive_533_, lean_object* v_x_534_, lean_object* v_h__1_535_, lean_object* v_h__2_536_){
_start:
{
if (lean_obj_tag(v_x_534_) == 0)
{
lean_object* v_val_537_; lean_object* v___x_538_; 
lean_dec(v_h__2_536_);
v_val_537_ = lean_ctor_get(v_x_534_, 0);
lean_inc(v_val_537_);
lean_dec_ref_known(v_x_534_, 1);
v___x_538_ = lean_apply_1(v_h__1_535_, v_val_537_);
return v___x_538_;
}
else
{
lean_object* v_f_539_; lean_object* v___x_540_; 
lean_dec(v_h__1_535_);
v_f_539_ = lean_ctor_get(v_x_534_, 0);
lean_inc(v_f_539_);
lean_dec_ref_known(v_x_534_, 1);
v___x_540_ = lean_apply_1(v_h__2_536_, v_f_539_);
return v___x_540_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd(lean_object* v_w_543_, lean_object* v_a_544_, lean_object* v_b_545_){
_start:
{
lean_object* v___x_546_; lean_object* v___x_547_; lean_object* v___x_548_; uint8_t v___x_549_; 
v___x_546_ = lean_nat_add(v_a_544_, v_b_545_);
v___x_547_ = lean_unsigned_to_nat(2u);
v___x_548_ = lean_nat_pow(v___x_547_, v_w_543_);
v___x_549_ = lean_nat_dec_lt(v___x_546_, v___x_548_);
lean_dec(v___x_548_);
lean_dec(v___x_546_);
if (v___x_549_ == 0)
{
lean_object* v___x_550_; 
v___x_550_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_550_;
}
else
{
lean_object* v___x_551_; lean_object* v___x_552_; 
v___x_551_ = l_BitVec_add(v_w_543_, v_a_544_, v_b_545_);
v___x_552_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_552_, 0, v___x_551_);
return v___x_552_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd___boxed(lean_object* v_w_553_, lean_object* v_a_554_, lean_object* v_b_555_){
_start:
{
lean_object* v_res_556_; 
v_res_556_ = lp_z__air_ZAir_uadd(v_w_553_, v_a_554_, v_b_555_);
lean_dec(v_b_555_);
lean_dec(v_a_554_);
lean_dec(v_w_553_);
return v_res_556_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap(lean_object* v_w_557_, lean_object* v_a_558_, lean_object* v_b_559_){
_start:
{
lean_object* v___x_560_; lean_object* v___x_561_; 
v___x_560_ = l_BitVec_add(v_w_557_, v_a_558_, v_b_559_);
v___x_561_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_561_, 0, v___x_560_);
return v___x_561_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap___boxed(lean_object* v_w_562_, lean_object* v_a_563_, lean_object* v_b_564_){
_start:
{
lean_object* v_res_565_; 
v_res_565_ = lp_z__air_ZAir_uaddWrap(v_w_562_, v_a_563_, v_b_564_);
lean_dec(v_b_564_);
lean_dec(v_a_563_);
lean_dec(v_w_562_);
return v_res_565_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub(lean_object* v_w_566_, lean_object* v_a_567_, lean_object* v_b_568_){
_start:
{
uint8_t v___x_569_; 
v___x_569_ = lean_nat_dec_le(v_b_568_, v_a_567_);
if (v___x_569_ == 0)
{
lean_object* v___x_570_; 
v___x_570_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_570_;
}
else
{
lean_object* v___x_571_; lean_object* v___x_572_; 
v___x_571_ = l_BitVec_sub(v_w_566_, v_a_567_, v_b_568_);
v___x_572_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_572_, 0, v___x_571_);
return v___x_572_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub___boxed(lean_object* v_w_573_, lean_object* v_a_574_, lean_object* v_b_575_){
_start:
{
lean_object* v_res_576_; 
v_res_576_ = lp_z__air_ZAir_usub(v_w_573_, v_a_574_, v_b_575_);
lean_dec(v_b_575_);
lean_dec(v_a_574_);
lean_dec(v_w_573_);
return v_res_576_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap(lean_object* v_w_577_, lean_object* v_a_578_, lean_object* v_b_579_){
_start:
{
lean_object* v___x_580_; lean_object* v___x_581_; 
v___x_580_ = l_BitVec_sub(v_w_577_, v_a_578_, v_b_579_);
v___x_581_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_581_, 0, v___x_580_);
return v___x_581_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap___boxed(lean_object* v_w_582_, lean_object* v_a_583_, lean_object* v_b_584_){
_start:
{
lean_object* v_res_585_; 
v_res_585_ = lp_z__air_ZAir_usubWrap(v_w_582_, v_a_583_, v_b_584_);
lean_dec(v_b_584_);
lean_dec(v_a_583_);
lean_dec(v_w_582_);
return v_res_585_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul(lean_object* v_w_586_, lean_object* v_a_587_, lean_object* v_b_588_){
_start:
{
lean_object* v___x_589_; lean_object* v___x_590_; lean_object* v___x_591_; uint8_t v___x_592_; 
v___x_589_ = lean_nat_mul(v_a_587_, v_b_588_);
v___x_590_ = lean_unsigned_to_nat(2u);
v___x_591_ = lean_nat_pow(v___x_590_, v_w_586_);
v___x_592_ = lean_nat_dec_lt(v___x_589_, v___x_591_);
lean_dec(v___x_591_);
lean_dec(v___x_589_);
if (v___x_592_ == 0)
{
lean_object* v___x_593_; 
v___x_593_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_593_;
}
else
{
lean_object* v___x_594_; lean_object* v___x_595_; 
v___x_594_ = l_BitVec_mul(v_w_586_, v_a_587_, v_b_588_);
v___x_595_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_595_, 0, v___x_594_);
return v___x_595_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul___boxed(lean_object* v_w_596_, lean_object* v_a_597_, lean_object* v_b_598_){
_start:
{
lean_object* v_res_599_; 
v_res_599_ = lp_z__air_ZAir_umul(v_w_596_, v_a_597_, v_b_598_);
lean_dec(v_b_598_);
lean_dec(v_a_597_);
lean_dec(v_w_596_);
return v_res_599_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap(lean_object* v_w_600_, lean_object* v_a_601_, lean_object* v_b_602_){
_start:
{
lean_object* v___x_603_; lean_object* v___x_604_; 
v___x_603_ = l_BitVec_mul(v_w_600_, v_a_601_, v_b_602_);
v___x_604_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_604_, 0, v___x_603_);
return v___x_604_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap___boxed(lean_object* v_w_605_, lean_object* v_a_606_, lean_object* v_b_607_){
_start:
{
lean_object* v_res_608_; 
v_res_608_ = lp_z__air_ZAir_umulWrap(v_w_605_, v_a_606_, v_b_607_);
lean_dec(v_b_607_);
lean_dec(v_a_606_);
lean_dec(v_w_605_);
return v_res_608_;
}
}
static lean_object* _init_lp_z__air_ZAir_uaddOverflow___closed__0(void){
_start:
{
lean_object* v___x_609_; lean_object* v___x_610_; 
v___x_609_ = lean_unsigned_to_nat(1u);
v___x_610_ = l_BitVec_ofNat(v___x_609_, v___x_609_);
return v___x_610_;
}
}
static lean_object* _init_lp_z__air_ZAir_uaddOverflow___closed__1(void){
_start:
{
lean_object* v___x_611_; lean_object* v___x_612_; lean_object* v___x_613_; 
v___x_611_ = lean_unsigned_to_nat(0u);
v___x_612_ = lean_unsigned_to_nat(1u);
v___x_613_ = l_BitVec_ofNat(v___x_612_, v___x_611_);
return v___x_613_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow(lean_object* v_w_614_, lean_object* v_a_615_, lean_object* v_b_616_){
_start:
{
lean_object* v___x_617_; lean_object* v___y_619_; lean_object* v___x_622_; lean_object* v___x_623_; lean_object* v___x_624_; uint8_t v___x_625_; 
v___x_617_ = l_BitVec_add(v_w_614_, v_a_615_, v_b_616_);
v___x_622_ = lean_nat_add(v_a_615_, v_b_616_);
v___x_623_ = lean_unsigned_to_nat(2u);
v___x_624_ = lean_nat_pow(v___x_623_, v_w_614_);
v___x_625_ = lean_nat_dec_lt(v___x_622_, v___x_624_);
lean_dec(v___x_624_);
lean_dec(v___x_622_);
if (v___x_625_ == 0)
{
lean_object* v___x_626_; 
v___x_626_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_619_ = v___x_626_;
goto v___jp_618_;
}
else
{
lean_object* v___x_627_; 
v___x_627_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_619_ = v___x_627_;
goto v___jp_618_;
}
v___jp_618_:
{
lean_object* v___x_620_; lean_object* v___x_621_; 
lean_inc(v___y_619_);
v___x_620_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_620_, 0, v___x_617_);
lean_ctor_set(v___x_620_, 1, v___y_619_);
v___x_621_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_621_, 0, v___x_620_);
return v___x_621_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow___boxed(lean_object* v_w_628_, lean_object* v_a_629_, lean_object* v_b_630_){
_start:
{
lean_object* v_res_631_; 
v_res_631_ = lp_z__air_ZAir_uaddOverflow(v_w_628_, v_a_629_, v_b_630_);
lean_dec(v_b_630_);
lean_dec(v_a_629_);
lean_dec(v_w_628_);
return v_res_631_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow(lean_object* v_w_632_, lean_object* v_a_633_, lean_object* v_b_634_){
_start:
{
lean_object* v___x_635_; lean_object* v___y_637_; uint8_t v___x_640_; 
v___x_635_ = l_BitVec_sub(v_w_632_, v_a_633_, v_b_634_);
v___x_640_ = lean_nat_dec_le(v_b_634_, v_a_633_);
if (v___x_640_ == 0)
{
lean_object* v___x_641_; 
v___x_641_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_637_ = v___x_641_;
goto v___jp_636_;
}
else
{
lean_object* v___x_642_; 
v___x_642_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_637_ = v___x_642_;
goto v___jp_636_;
}
v___jp_636_:
{
lean_object* v___x_638_; lean_object* v___x_639_; 
lean_inc(v___y_637_);
v___x_638_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_638_, 0, v___x_635_);
lean_ctor_set(v___x_638_, 1, v___y_637_);
v___x_639_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_639_, 0, v___x_638_);
return v___x_639_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow___boxed(lean_object* v_w_643_, lean_object* v_a_644_, lean_object* v_b_645_){
_start:
{
lean_object* v_res_646_; 
v_res_646_ = lp_z__air_ZAir_usubOverflow(v_w_643_, v_a_644_, v_b_645_);
lean_dec(v_b_645_);
lean_dec(v_a_644_);
lean_dec(v_w_643_);
return v_res_646_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow(lean_object* v_w_647_, lean_object* v_a_648_, lean_object* v_b_649_){
_start:
{
lean_object* v___x_650_; lean_object* v___y_652_; lean_object* v___x_655_; lean_object* v___x_656_; lean_object* v___x_657_; uint8_t v___x_658_; 
v___x_650_ = l_BitVec_mul(v_w_647_, v_a_648_, v_b_649_);
v___x_655_ = lean_nat_mul(v_a_648_, v_b_649_);
v___x_656_ = lean_unsigned_to_nat(2u);
v___x_657_ = lean_nat_pow(v___x_656_, v_w_647_);
v___x_658_ = lean_nat_dec_lt(v___x_655_, v___x_657_);
lean_dec(v___x_657_);
lean_dec(v___x_655_);
if (v___x_658_ == 0)
{
lean_object* v___x_659_; 
v___x_659_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_652_ = v___x_659_;
goto v___jp_651_;
}
else
{
lean_object* v___x_660_; 
v___x_660_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_652_ = v___x_660_;
goto v___jp_651_;
}
v___jp_651_:
{
lean_object* v___x_653_; lean_object* v___x_654_; 
lean_inc(v___y_652_);
v___x_653_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_653_, 0, v___x_650_);
lean_ctor_set(v___x_653_, 1, v___y_652_);
v___x_654_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_654_, 0, v___x_653_);
return v___x_654_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow___boxed(lean_object* v_w_661_, lean_object* v_a_662_, lean_object* v_b_663_){
_start:
{
lean_object* v_res_664_; 
v_res_664_ = lp_z__air_ZAir_umulOverflow(v_w_661_, v_a_662_, v_b_663_);
lean_dec(v_b_663_);
lean_dec(v_a_662_);
lean_dec(v_w_661_);
return v_res_664_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd(lean_object* v_w_665_, lean_object* v_a_666_, lean_object* v_b_667_){
_start:
{
lean_object* v___x_670_; lean_object* v___x_671_; lean_object* v_sum_672_; lean_object* v___x_673_; lean_object* v___x_674_; lean_object* v___x_675_; lean_object* v___x_676_; lean_object* v___x_677_; uint8_t v___x_678_; 
lean_inc(v_a_666_);
v___x_670_ = l_BitVec_toInt(v_w_665_, v_a_666_);
lean_inc(v_b_667_);
v___x_671_ = l_BitVec_toInt(v_w_665_, v_b_667_);
v_sum_672_ = lean_int_add(v___x_670_, v___x_671_);
lean_dec(v___x_671_);
lean_dec(v___x_670_);
v___x_673_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___x_674_ = lean_unsigned_to_nat(1u);
v___x_675_ = lean_nat_sub(v_w_665_, v___x_674_);
v___x_676_ = l_Int_pow(v___x_673_, v___x_675_);
lean_dec(v___x_675_);
v___x_677_ = lean_int_neg(v___x_676_);
v___x_678_ = lean_int_dec_le(v___x_677_, v_sum_672_);
lean_dec(v___x_677_);
if (v___x_678_ == 0)
{
lean_dec(v___x_676_);
lean_dec(v_sum_672_);
lean_dec(v_b_667_);
lean_dec(v_a_666_);
goto v___jp_668_;
}
else
{
uint8_t v___x_679_; 
v___x_679_ = lean_int_dec_lt(v_sum_672_, v___x_676_);
lean_dec(v___x_676_);
lean_dec(v_sum_672_);
if (v___x_679_ == 0)
{
lean_dec(v_b_667_);
lean_dec(v_a_666_);
goto v___jp_668_;
}
else
{
lean_object* v___x_680_; lean_object* v___x_681_; 
v___x_680_ = l_BitVec_add(v_w_665_, v_a_666_, v_b_667_);
lean_dec(v_b_667_);
lean_dec(v_a_666_);
v___x_681_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_681_, 0, v___x_680_);
return v___x_681_;
}
}
v___jp_668_:
{
lean_object* v___x_669_; 
v___x_669_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_669_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd___boxed(lean_object* v_w_682_, lean_object* v_a_683_, lean_object* v_b_684_){
_start:
{
lean_object* v_res_685_; 
v_res_685_ = lp_z__air_ZAir_sadd(v_w_682_, v_a_683_, v_b_684_);
lean_dec(v_w_682_);
return v_res_685_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub(lean_object* v_w_686_, lean_object* v_a_687_, lean_object* v_b_688_){
_start:
{
lean_object* v___x_691_; lean_object* v___x_692_; lean_object* v_diff_693_; lean_object* v___x_694_; lean_object* v___x_695_; lean_object* v___x_696_; lean_object* v___x_697_; lean_object* v___x_698_; uint8_t v___x_699_; 
lean_inc(v_a_687_);
v___x_691_ = l_BitVec_toInt(v_w_686_, v_a_687_);
lean_inc(v_b_688_);
v___x_692_ = l_BitVec_toInt(v_w_686_, v_b_688_);
v_diff_693_ = lean_int_sub(v___x_691_, v___x_692_);
lean_dec(v___x_692_);
lean_dec(v___x_691_);
v___x_694_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___x_695_ = lean_unsigned_to_nat(1u);
v___x_696_ = lean_nat_sub(v_w_686_, v___x_695_);
v___x_697_ = l_Int_pow(v___x_694_, v___x_696_);
lean_dec(v___x_696_);
v___x_698_ = lean_int_neg(v___x_697_);
v___x_699_ = lean_int_dec_le(v___x_698_, v_diff_693_);
lean_dec(v___x_698_);
if (v___x_699_ == 0)
{
lean_dec(v___x_697_);
lean_dec(v_diff_693_);
lean_dec(v_b_688_);
lean_dec(v_a_687_);
goto v___jp_689_;
}
else
{
uint8_t v___x_700_; 
v___x_700_ = lean_int_dec_lt(v_diff_693_, v___x_697_);
lean_dec(v___x_697_);
lean_dec(v_diff_693_);
if (v___x_700_ == 0)
{
lean_dec(v_b_688_);
lean_dec(v_a_687_);
goto v___jp_689_;
}
else
{
lean_object* v___x_701_; lean_object* v___x_702_; 
v___x_701_ = l_BitVec_sub(v_w_686_, v_a_687_, v_b_688_);
lean_dec(v_b_688_);
lean_dec(v_a_687_);
v___x_702_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_702_, 0, v___x_701_);
return v___x_702_;
}
}
v___jp_689_:
{
lean_object* v___x_690_; 
v___x_690_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_690_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub___boxed(lean_object* v_w_703_, lean_object* v_a_704_, lean_object* v_b_705_){
_start:
{
lean_object* v_res_706_; 
v_res_706_ = lp_z__air_ZAir_ssub(v_w_703_, v_a_704_, v_b_705_);
lean_dec(v_w_703_);
return v_res_706_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul(lean_object* v_w_707_, lean_object* v_a_708_, lean_object* v_b_709_){
_start:
{
lean_object* v___x_712_; lean_object* v___x_713_; lean_object* v_prod_714_; lean_object* v___x_715_; lean_object* v___x_716_; lean_object* v___x_717_; lean_object* v___x_718_; lean_object* v___x_719_; uint8_t v___x_720_; 
lean_inc(v_a_708_);
v___x_712_ = l_BitVec_toInt(v_w_707_, v_a_708_);
lean_inc(v_b_709_);
v___x_713_ = l_BitVec_toInt(v_w_707_, v_b_709_);
v_prod_714_ = lean_int_mul(v___x_712_, v___x_713_);
lean_dec(v___x_713_);
lean_dec(v___x_712_);
v___x_715_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__8, &lp_z__air_ZAir_instReprFault_repr___closed__8_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__8);
v___x_716_ = lean_unsigned_to_nat(1u);
v___x_717_ = lean_nat_sub(v_w_707_, v___x_716_);
v___x_718_ = l_Int_pow(v___x_715_, v___x_717_);
lean_dec(v___x_717_);
v___x_719_ = lean_int_neg(v___x_718_);
v___x_720_ = lean_int_dec_le(v___x_719_, v_prod_714_);
lean_dec(v___x_719_);
if (v___x_720_ == 0)
{
lean_dec(v___x_718_);
lean_dec(v_prod_714_);
lean_dec(v_b_709_);
lean_dec(v_a_708_);
goto v___jp_710_;
}
else
{
uint8_t v___x_721_; 
v___x_721_ = lean_int_dec_lt(v_prod_714_, v___x_718_);
lean_dec(v___x_718_);
lean_dec(v_prod_714_);
if (v___x_721_ == 0)
{
lean_dec(v_b_709_);
lean_dec(v_a_708_);
goto v___jp_710_;
}
else
{
lean_object* v___x_722_; lean_object* v___x_723_; 
v___x_722_ = l_BitVec_mul(v_w_707_, v_a_708_, v_b_709_);
lean_dec(v_b_709_);
lean_dec(v_a_708_);
v___x_723_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_723_, 0, v___x_722_);
return v___x_723_;
}
}
v___jp_710_:
{
lean_object* v___x_711_; 
v___x_711_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_711_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul___boxed(lean_object* v_w_724_, lean_object* v_a_725_, lean_object* v_b_726_){
_start:
{
lean_object* v_res_727_; 
v_res_727_ = lp_z__air_ZAir_smul(v_w_724_, v_a_725_, v_b_726_);
lean_dec(v_w_724_);
return v_res_727_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg(lean_object* v_a_730_, lean_object* v_b_731_){
_start:
{
lean_object* v___x_732_; uint8_t v___x_733_; 
v___x_732_ = lean_unsigned_to_nat(0u);
v___x_733_ = lean_nat_dec_eq(v_b_731_, v___x_732_);
if (v___x_733_ == 0)
{
lean_object* v___x_734_; lean_object* v___x_735_; 
v___x_734_ = lean_nat_div(v_a_730_, v_b_731_);
v___x_735_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_735_, 0, v___x_734_);
return v___x_735_;
}
else
{
lean_object* v___x_736_; 
v___x_736_ = ((lean_object*)(lp_z__air_ZAir_udiv___redArg___closed__0));
return v___x_736_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg___boxed(lean_object* v_a_737_, lean_object* v_b_738_){
_start:
{
lean_object* v_res_739_; 
v_res_739_ = lp_z__air_ZAir_udiv___redArg(v_a_737_, v_b_738_);
lean_dec(v_b_738_);
lean_dec(v_a_737_);
return v_res_739_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv(lean_object* v_w_740_, lean_object* v_a_741_, lean_object* v_b_742_){
_start:
{
lean_object* v___x_743_; 
v___x_743_ = lp_z__air_ZAir_udiv___redArg(v_a_741_, v_b_742_);
return v___x_743_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___boxed(lean_object* v_w_744_, lean_object* v_a_745_, lean_object* v_b_746_){
_start:
{
lean_object* v_res_747_; 
v_res_747_ = lp_z__air_ZAir_udiv(v_w_744_, v_a_745_, v_b_746_);
lean_dec(v_b_746_);
lean_dec(v_a_745_);
lean_dec(v_w_744_);
return v_res_747_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg(lean_object* v_a_748_, lean_object* v_b_749_){
_start:
{
lean_object* v___x_750_; uint8_t v___x_751_; 
v___x_750_ = lean_unsigned_to_nat(0u);
v___x_751_ = lean_nat_dec_eq(v_b_749_, v___x_750_);
if (v___x_751_ == 0)
{
lean_object* v___x_752_; lean_object* v___x_753_; 
v___x_752_ = lean_nat_mod(v_a_748_, v_b_749_);
v___x_753_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_753_, 0, v___x_752_);
return v___x_753_;
}
else
{
lean_object* v___x_754_; 
v___x_754_ = ((lean_object*)(lp_z__air_ZAir_udiv___redArg___closed__0));
return v___x_754_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg___boxed(lean_object* v_a_755_, lean_object* v_b_756_){
_start:
{
lean_object* v_res_757_; 
v_res_757_ = lp_z__air_ZAir_urem___redArg(v_a_755_, v_b_756_);
lean_dec(v_b_756_);
lean_dec(v_a_755_);
return v_res_757_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem(lean_object* v_w_758_, lean_object* v_a_759_, lean_object* v_b_760_){
_start:
{
lean_object* v___x_761_; 
v___x_761_ = lp_z__air_ZAir_urem___redArg(v_a_759_, v_b_760_);
return v___x_761_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___boxed(lean_object* v_w_762_, lean_object* v_a_763_, lean_object* v_b_764_){
_start:
{
lean_object* v_res_765_; 
v_res_765_ = lp_z__air_ZAir_urem(v_w_762_, v_a_763_, v_b_764_);
lean_dec(v_b_764_);
lean_dec(v_a_763_);
lean_dec(v_w_762_);
return v_res_765_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg(lean_object* v_a_766_, lean_object* v_b_767_){
_start:
{
lean_object* v___x_768_; lean_object* v___x_769_; 
v___x_768_ = lean_nat_land(v_a_766_, v_b_767_);
v___x_769_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_769_, 0, v___x_768_);
return v___x_769_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg___boxed(lean_object* v_a_770_, lean_object* v_b_771_){
_start:
{
lean_object* v_res_772_; 
v_res_772_ = lp_z__air_ZAir_bitAnd___redArg(v_a_770_, v_b_771_);
lean_dec(v_b_771_);
lean_dec(v_a_770_);
return v_res_772_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd(lean_object* v_w_773_, lean_object* v_a_774_, lean_object* v_b_775_){
_start:
{
lean_object* v___x_776_; 
v___x_776_ = lp_z__air_ZAir_bitAnd___redArg(v_a_774_, v_b_775_);
return v___x_776_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___boxed(lean_object* v_w_777_, lean_object* v_a_778_, lean_object* v_b_779_){
_start:
{
lean_object* v_res_780_; 
v_res_780_ = lp_z__air_ZAir_bitAnd(v_w_777_, v_a_778_, v_b_779_);
lean_dec(v_b_779_);
lean_dec(v_a_778_);
lean_dec(v_w_777_);
return v_res_780_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg(lean_object* v_a_781_, lean_object* v_b_782_){
_start:
{
lean_object* v___x_783_; lean_object* v___x_784_; 
v___x_783_ = lean_nat_lor(v_a_781_, v_b_782_);
v___x_784_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_784_, 0, v___x_783_);
return v___x_784_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg___boxed(lean_object* v_a_785_, lean_object* v_b_786_){
_start:
{
lean_object* v_res_787_; 
v_res_787_ = lp_z__air_ZAir_bitOr___redArg(v_a_785_, v_b_786_);
lean_dec(v_b_786_);
lean_dec(v_a_785_);
return v_res_787_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr(lean_object* v_w_788_, lean_object* v_a_789_, lean_object* v_b_790_){
_start:
{
lean_object* v___x_791_; 
v___x_791_ = lp_z__air_ZAir_bitOr___redArg(v_a_789_, v_b_790_);
return v___x_791_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___boxed(lean_object* v_w_792_, lean_object* v_a_793_, lean_object* v_b_794_){
_start:
{
lean_object* v_res_795_; 
v_res_795_ = lp_z__air_ZAir_bitOr(v_w_792_, v_a_793_, v_b_794_);
lean_dec(v_b_794_);
lean_dec(v_a_793_);
lean_dec(v_w_792_);
return v_res_795_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg(lean_object* v_a_796_, lean_object* v_b_797_){
_start:
{
lean_object* v___x_798_; lean_object* v___x_799_; 
v___x_798_ = lean_nat_lxor(v_a_796_, v_b_797_);
v___x_799_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_799_, 0, v___x_798_);
return v___x_799_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg___boxed(lean_object* v_a_800_, lean_object* v_b_801_){
_start:
{
lean_object* v_res_802_; 
v_res_802_ = lp_z__air_ZAir_bitXor___redArg(v_a_800_, v_b_801_);
lean_dec(v_b_801_);
lean_dec(v_a_800_);
return v_res_802_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor(lean_object* v_w_803_, lean_object* v_a_804_, lean_object* v_b_805_){
_start:
{
lean_object* v___x_806_; 
v___x_806_ = lp_z__air_ZAir_bitXor___redArg(v_a_804_, v_b_805_);
return v___x_806_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___boxed(lean_object* v_w_807_, lean_object* v_a_808_, lean_object* v_b_809_){
_start:
{
lean_object* v_res_810_; 
v_res_810_ = lp_z__air_ZAir_bitXor(v_w_807_, v_a_808_, v_b_809_);
lean_dec(v_b_809_);
lean_dec(v_a_808_);
lean_dec(v_w_807_);
return v_res_810_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot(lean_object* v_w_811_, lean_object* v_a_812_){
_start:
{
lean_object* v___x_813_; lean_object* v___x_814_; 
v___x_813_ = l_BitVec_not(v_w_811_, v_a_812_);
v___x_814_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_814_, 0, v___x_813_);
return v___x_814_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot___boxed(lean_object* v_w_815_, lean_object* v_a_816_){
_start:
{
lean_object* v_res_817_; 
v_res_817_ = lp_z__air_ZAir_bitNot(v_w_815_, v_a_816_);
lean_dec(v_a_816_);
lean_dec(v_w_815_);
return v_res_817_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg(lean_object* v_w_818_, lean_object* v_a_819_, lean_object* v_s_820_){
_start:
{
uint8_t v___x_821_; 
v___x_821_ = lean_nat_dec_lt(v_s_820_, v_w_818_);
if (v___x_821_ == 0)
{
lean_object* v___x_822_; 
v___x_822_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_822_;
}
else
{
lean_object* v___x_823_; lean_object* v___x_824_; 
v___x_823_ = l_BitVec_shiftLeft(v_w_818_, v_a_819_, v_s_820_);
v___x_824_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_824_, 0, v___x_823_);
return v___x_824_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg___boxed(lean_object* v_w_825_, lean_object* v_a_826_, lean_object* v_s_827_){
_start:
{
lean_object* v_res_828_; 
v_res_828_ = lp_z__air_ZAir_shl___redArg(v_w_825_, v_a_826_, v_s_827_);
lean_dec(v_s_827_);
lean_dec(v_a_826_);
lean_dec(v_w_825_);
return v_res_828_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl(lean_object* v_w_829_, lean_object* v_k_830_, lean_object* v_a_831_, lean_object* v_s_832_){
_start:
{
lean_object* v___x_833_; 
v___x_833_ = lp_z__air_ZAir_shl___redArg(v_w_829_, v_a_831_, v_s_832_);
return v___x_833_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___boxed(lean_object* v_w_834_, lean_object* v_k_835_, lean_object* v_a_836_, lean_object* v_s_837_){
_start:
{
lean_object* v_res_838_; 
v_res_838_ = lp_z__air_ZAir_shl(v_w_834_, v_k_835_, v_a_836_, v_s_837_);
lean_dec(v_s_837_);
lean_dec(v_a_836_);
lean_dec(v_k_835_);
lean_dec(v_w_834_);
return v_res_838_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg(lean_object* v_w_839_, lean_object* v_a_840_, lean_object* v_s_841_){
_start:
{
uint8_t v___x_842_; 
v___x_842_ = lean_nat_dec_lt(v_s_841_, v_w_839_);
if (v___x_842_ == 0)
{
lean_object* v___x_843_; 
v___x_843_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_843_;
}
else
{
lean_object* v___x_844_; lean_object* v___x_845_; 
v___x_844_ = lean_nat_shiftr(v_a_840_, v_s_841_);
v___x_845_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_845_, 0, v___x_844_);
return v___x_845_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg___boxed(lean_object* v_w_846_, lean_object* v_a_847_, lean_object* v_s_848_){
_start:
{
lean_object* v_res_849_; 
v_res_849_ = lp_z__air_ZAir_ushr___redArg(v_w_846_, v_a_847_, v_s_848_);
lean_dec(v_s_848_);
lean_dec(v_a_847_);
lean_dec(v_w_846_);
return v_res_849_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr(lean_object* v_w_850_, lean_object* v_k_851_, lean_object* v_a_852_, lean_object* v_s_853_){
_start:
{
lean_object* v___x_854_; 
v___x_854_ = lp_z__air_ZAir_ushr___redArg(v_w_850_, v_a_852_, v_s_853_);
return v___x_854_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___boxed(lean_object* v_w_855_, lean_object* v_k_856_, lean_object* v_a_857_, lean_object* v_s_858_){
_start:
{
lean_object* v_res_859_; 
v_res_859_ = lp_z__air_ZAir_ushr(v_w_855_, v_k_856_, v_a_857_, v_s_858_);
lean_dec(v_s_858_);
lean_dec(v_a_857_);
lean_dec(v_k_856_);
lean_dec(v_w_855_);
return v_res_859_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg(lean_object* v_w_860_, lean_object* v_a_861_, lean_object* v_s_862_){
_start:
{
uint8_t v___x_863_; 
v___x_863_ = lean_nat_dec_lt(v_s_862_, v_w_860_);
if (v___x_863_ == 0)
{
lean_object* v___x_864_; 
lean_dec(v_a_861_);
v___x_864_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_864_;
}
else
{
lean_object* v___x_865_; lean_object* v___x_866_; 
v___x_865_ = l_BitVec_sshiftRight(v_w_860_, v_a_861_, v_s_862_);
v___x_866_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_866_, 0, v___x_865_);
return v___x_866_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg___boxed(lean_object* v_w_867_, lean_object* v_a_868_, lean_object* v_s_869_){
_start:
{
lean_object* v_res_870_; 
v_res_870_ = lp_z__air_ZAir_sshr___redArg(v_w_867_, v_a_868_, v_s_869_);
lean_dec(v_s_869_);
lean_dec(v_w_867_);
return v_res_870_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr(lean_object* v_w_871_, lean_object* v_k_872_, lean_object* v_a_873_, lean_object* v_s_874_){
_start:
{
lean_object* v___x_875_; 
v___x_875_ = lp_z__air_ZAir_sshr___redArg(v_w_871_, v_a_873_, v_s_874_);
return v___x_875_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___boxed(lean_object* v_w_876_, lean_object* v_k_877_, lean_object* v_a_878_, lean_object* v_s_879_){
_start:
{
lean_object* v_res_880_; 
v_res_880_ = lp_z__air_ZAir_sshr(v_w_876_, v_k_877_, v_a_878_, v_s_879_);
lean_dec(v_s_879_);
lean_dec(v_k_877_);
lean_dec(v_w_876_);
return v_res_880_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot(uint8_t v_a_887_){
_start:
{
if (v_a_887_ == 0)
{
lean_object* v___x_888_; 
v___x_888_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__0));
return v___x_888_;
}
else
{
lean_object* v___x_889_; 
v___x_889_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__1));
return v___x_889_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot___boxed(lean_object* v_a_890_){
_start:
{
uint8_t v_a_boxed_891_; lean_object* v_res_892_; 
v_a_boxed_891_ = lean_unbox(v_a_890_);
v_res_892_ = lp_z__air_ZAir_boolNot(v_a_boxed_891_);
return v_res_892_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd(uint8_t v_a_893_, uint8_t v_b_894_){
_start:
{
if (v_a_893_ == 0)
{
lean_object* v___x_895_; lean_object* v___x_896_; 
v___x_895_ = lean_box(v_a_893_);
v___x_896_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_896_, 0, v___x_895_);
return v___x_896_;
}
else
{
lean_object* v___x_897_; lean_object* v___x_898_; 
v___x_897_ = lean_box(v_b_894_);
v___x_898_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_898_, 0, v___x_897_);
return v___x_898_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd___boxed(lean_object* v_a_899_, lean_object* v_b_900_){
_start:
{
uint8_t v_a_boxed_901_; uint8_t v_b_boxed_902_; lean_object* v_res_903_; 
v_a_boxed_901_ = lean_unbox(v_a_899_);
v_b_boxed_902_ = lean_unbox(v_b_900_);
v_res_903_ = lp_z__air_ZAir_boolAnd(v_a_boxed_901_, v_b_boxed_902_);
return v_res_903_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr(uint8_t v_a_904_, uint8_t v_b_905_){
_start:
{
if (v_a_904_ == 0)
{
lean_object* v___x_906_; lean_object* v___x_907_; 
v___x_906_ = lean_box(v_b_905_);
v___x_907_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_907_, 0, v___x_906_);
return v___x_907_;
}
else
{
lean_object* v___x_908_; lean_object* v___x_909_; 
v___x_908_ = lean_box(v_a_904_);
v___x_909_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_909_, 0, v___x_908_);
return v___x_909_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr___boxed(lean_object* v_a_910_, lean_object* v_b_911_){
_start:
{
uint8_t v_a_boxed_912_; uint8_t v_b_boxed_913_; lean_object* v_res_914_; 
v_a_boxed_912_ = lean_unbox(v_a_910_);
v_b_boxed_913_ = lean_unbox(v_b_911_);
v_res_914_ = lp_z__air_ZAir_boolOr(v_a_boxed_912_, v_b_boxed_913_);
return v_res_914_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq___redArg(lean_object* v_inst_915_, lean_object* v_a_916_, lean_object* v_b_917_){
_start:
{
lean_object* v___x_918_; lean_object* v___x_919_; 
v___x_918_ = lean_apply_2(v_inst_915_, v_a_916_, v_b_917_);
v___x_919_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_919_, 0, v___x_918_);
return v___x_919_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq(lean_object* v_00_u03b1_920_, lean_object* v_inst_921_, lean_object* v_a_922_, lean_object* v_b_923_){
_start:
{
lean_object* v___x_924_; 
v___x_924_ = lp_z__air_ZAir_cmpEq___redArg(v_inst_921_, v_a_922_, v_b_923_);
return v___x_924_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq___redArg(lean_object* v_inst_925_, lean_object* v_a_926_, lean_object* v_b_927_){
_start:
{
lean_object* v___x_928_; uint8_t v___x_929_; 
v___x_928_ = lean_apply_2(v_inst_925_, v_a_926_, v_b_927_);
v___x_929_ = lean_unbox(v___x_928_);
if (v___x_929_ == 0)
{
lean_object* v___x_930_; 
v___x_930_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__0));
return v___x_930_;
}
else
{
lean_object* v___x_931_; 
v___x_931_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__1));
return v___x_931_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq(lean_object* v_00_u03b1_932_, lean_object* v_inst_933_, lean_object* v_a_934_, lean_object* v_b_935_){
_start:
{
lean_object* v___x_936_; 
v___x_936_ = lp_z__air_ZAir_cmpNeq___redArg(v_inst_933_, v_a_934_, v_b_935_);
return v___x_936_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg(lean_object* v_a_937_, lean_object* v_b_938_){
_start:
{
uint8_t v___x_939_; lean_object* v___x_940_; lean_object* v___x_941_; 
v___x_939_ = lean_nat_dec_lt(v_a_937_, v_b_938_);
v___x_940_ = lean_box(v___x_939_);
v___x_941_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_941_, 0, v___x_940_);
return v___x_941_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg___boxed(lean_object* v_a_942_, lean_object* v_b_943_){
_start:
{
lean_object* v_res_944_; 
v_res_944_ = lp_z__air_ZAir_ucmpLt___redArg(v_a_942_, v_b_943_);
lean_dec(v_b_943_);
lean_dec(v_a_942_);
return v_res_944_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt(lean_object* v_w_945_, lean_object* v_a_946_, lean_object* v_b_947_){
_start:
{
lean_object* v___x_948_; 
v___x_948_ = lp_z__air_ZAir_ucmpLt___redArg(v_a_946_, v_b_947_);
return v___x_948_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___boxed(lean_object* v_w_949_, lean_object* v_a_950_, lean_object* v_b_951_){
_start:
{
lean_object* v_res_952_; 
v_res_952_ = lp_z__air_ZAir_ucmpLt(v_w_949_, v_a_950_, v_b_951_);
lean_dec(v_b_951_);
lean_dec(v_a_950_);
lean_dec(v_w_949_);
return v_res_952_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg(lean_object* v_a_953_, lean_object* v_b_954_){
_start:
{
uint8_t v___x_955_; lean_object* v___x_956_; lean_object* v___x_957_; 
v___x_955_ = lean_nat_dec_le(v_a_953_, v_b_954_);
v___x_956_ = lean_box(v___x_955_);
v___x_957_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_957_, 0, v___x_956_);
return v___x_957_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg___boxed(lean_object* v_a_958_, lean_object* v_b_959_){
_start:
{
lean_object* v_res_960_; 
v_res_960_ = lp_z__air_ZAir_ucmpLte___redArg(v_a_958_, v_b_959_);
lean_dec(v_b_959_);
lean_dec(v_a_958_);
return v_res_960_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte(lean_object* v_w_961_, lean_object* v_a_962_, lean_object* v_b_963_){
_start:
{
lean_object* v___x_964_; 
v___x_964_ = lp_z__air_ZAir_ucmpLte___redArg(v_a_962_, v_b_963_);
return v___x_964_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___boxed(lean_object* v_w_965_, lean_object* v_a_966_, lean_object* v_b_967_){
_start:
{
lean_object* v_res_968_; 
v_res_968_ = lp_z__air_ZAir_ucmpLte(v_w_965_, v_a_966_, v_b_967_);
lean_dec(v_b_967_);
lean_dec(v_a_966_);
lean_dec(v_w_965_);
return v_res_968_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg(lean_object* v_a_969_, lean_object* v_b_970_){
_start:
{
uint8_t v___x_971_; lean_object* v___x_972_; lean_object* v___x_973_; 
v___x_971_ = lean_nat_dec_lt(v_b_970_, v_a_969_);
v___x_972_ = lean_box(v___x_971_);
v___x_973_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_973_, 0, v___x_972_);
return v___x_973_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg___boxed(lean_object* v_a_974_, lean_object* v_b_975_){
_start:
{
lean_object* v_res_976_; 
v_res_976_ = lp_z__air_ZAir_ucmpGt___redArg(v_a_974_, v_b_975_);
lean_dec(v_b_975_);
lean_dec(v_a_974_);
return v_res_976_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt(lean_object* v_w_977_, lean_object* v_a_978_, lean_object* v_b_979_){
_start:
{
lean_object* v___x_980_; 
v___x_980_ = lp_z__air_ZAir_ucmpGt___redArg(v_a_978_, v_b_979_);
return v___x_980_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___boxed(lean_object* v_w_981_, lean_object* v_a_982_, lean_object* v_b_983_){
_start:
{
lean_object* v_res_984_; 
v_res_984_ = lp_z__air_ZAir_ucmpGt(v_w_981_, v_a_982_, v_b_983_);
lean_dec(v_b_983_);
lean_dec(v_a_982_);
lean_dec(v_w_981_);
return v_res_984_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg(lean_object* v_a_985_, lean_object* v_b_986_){
_start:
{
uint8_t v___x_987_; lean_object* v___x_988_; lean_object* v___x_989_; 
v___x_987_ = lean_nat_dec_le(v_b_986_, v_a_985_);
v___x_988_ = lean_box(v___x_987_);
v___x_989_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_989_, 0, v___x_988_);
return v___x_989_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg___boxed(lean_object* v_a_990_, lean_object* v_b_991_){
_start:
{
lean_object* v_res_992_; 
v_res_992_ = lp_z__air_ZAir_ucmpGte___redArg(v_a_990_, v_b_991_);
lean_dec(v_b_991_);
lean_dec(v_a_990_);
return v_res_992_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte(lean_object* v_w_993_, lean_object* v_a_994_, lean_object* v_b_995_){
_start:
{
lean_object* v___x_996_; 
v___x_996_ = lp_z__air_ZAir_ucmpGte___redArg(v_a_994_, v_b_995_);
return v___x_996_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___boxed(lean_object* v_w_997_, lean_object* v_a_998_, lean_object* v_b_999_){
_start:
{
lean_object* v_res_1000_; 
v_res_1000_ = lp_z__air_ZAir_ucmpGte(v_w_997_, v_a_998_, v_b_999_);
lean_dec(v_b_999_);
lean_dec(v_a_998_);
lean_dec(v_w_997_);
return v_res_1000_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt(lean_object* v_w_1001_, lean_object* v_a_1002_, lean_object* v_b_1003_){
_start:
{
lean_object* v___x_1004_; lean_object* v___x_1005_; uint8_t v___x_1006_; lean_object* v___x_1007_; lean_object* v___x_1008_; 
v___x_1004_ = l_BitVec_toInt(v_w_1001_, v_a_1002_);
v___x_1005_ = l_BitVec_toInt(v_w_1001_, v_b_1003_);
v___x_1006_ = lean_int_dec_lt(v___x_1004_, v___x_1005_);
lean_dec(v___x_1005_);
lean_dec(v___x_1004_);
v___x_1007_ = lean_box(v___x_1006_);
v___x_1008_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1008_, 0, v___x_1007_);
return v___x_1008_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt___boxed(lean_object* v_w_1009_, lean_object* v_a_1010_, lean_object* v_b_1011_){
_start:
{
lean_object* v_res_1012_; 
v_res_1012_ = lp_z__air_ZAir_scmpLt(v_w_1009_, v_a_1010_, v_b_1011_);
lean_dec(v_w_1009_);
return v_res_1012_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte(lean_object* v_w_1013_, lean_object* v_a_1014_, lean_object* v_b_1015_){
_start:
{
lean_object* v___x_1016_; lean_object* v___x_1017_; uint8_t v___x_1018_; lean_object* v___x_1019_; lean_object* v___x_1020_; 
v___x_1016_ = l_BitVec_toInt(v_w_1013_, v_a_1014_);
v___x_1017_ = l_BitVec_toInt(v_w_1013_, v_b_1015_);
v___x_1018_ = lean_int_dec_le(v___x_1016_, v___x_1017_);
lean_dec(v___x_1017_);
lean_dec(v___x_1016_);
v___x_1019_ = lean_box(v___x_1018_);
v___x_1020_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1020_, 0, v___x_1019_);
return v___x_1020_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte___boxed(lean_object* v_w_1021_, lean_object* v_a_1022_, lean_object* v_b_1023_){
_start:
{
lean_object* v_res_1024_; 
v_res_1024_ = lp_z__air_ZAir_scmpLte(v_w_1021_, v_a_1022_, v_b_1023_);
lean_dec(v_w_1021_);
return v_res_1024_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt(lean_object* v_w_1025_, lean_object* v_a_1026_, lean_object* v_b_1027_){
_start:
{
lean_object* v___x_1028_; lean_object* v___x_1029_; uint8_t v___x_1030_; lean_object* v___x_1031_; lean_object* v___x_1032_; 
v___x_1028_ = l_BitVec_toInt(v_w_1025_, v_b_1027_);
v___x_1029_ = l_BitVec_toInt(v_w_1025_, v_a_1026_);
v___x_1030_ = lean_int_dec_lt(v___x_1028_, v___x_1029_);
lean_dec(v___x_1029_);
lean_dec(v___x_1028_);
v___x_1031_ = lean_box(v___x_1030_);
v___x_1032_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1032_, 0, v___x_1031_);
return v___x_1032_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt___boxed(lean_object* v_w_1033_, lean_object* v_a_1034_, lean_object* v_b_1035_){
_start:
{
lean_object* v_res_1036_; 
v_res_1036_ = lp_z__air_ZAir_scmpGt(v_w_1033_, v_a_1034_, v_b_1035_);
lean_dec(v_w_1033_);
return v_res_1036_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte(lean_object* v_w_1037_, lean_object* v_a_1038_, lean_object* v_b_1039_){
_start:
{
lean_object* v___x_1040_; lean_object* v___x_1041_; uint8_t v___x_1042_; lean_object* v___x_1043_; lean_object* v___x_1044_; 
v___x_1040_ = l_BitVec_toInt(v_w_1037_, v_b_1039_);
v___x_1041_ = l_BitVec_toInt(v_w_1037_, v_a_1038_);
v___x_1042_ = lean_int_dec_le(v___x_1040_, v___x_1041_);
lean_dec(v___x_1041_);
lean_dec(v___x_1040_);
v___x_1043_ = lean_box(v___x_1042_);
v___x_1044_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1044_, 0, v___x_1043_);
return v___x_1044_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte___boxed(lean_object* v_w_1045_, lean_object* v_a_1046_, lean_object* v_b_1047_){
_start:
{
lean_object* v_res_1048_; 
v_res_1048_ = lp_z__air_ZAir_scmpGte(v_w_1045_, v_a_1046_, v_b_1047_);
lean_dec(v_w_1045_);
return v_res_1048_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast(lean_object* v_dst_1049_, lean_object* v_src_1050_, lean_object* v_a_1051_){
_start:
{
lean_object* v___x_1052_; lean_object* v___x_1053_; uint8_t v___x_1054_; 
v___x_1052_ = lean_unsigned_to_nat(2u);
v___x_1053_ = lean_nat_pow(v___x_1052_, v_dst_1049_);
v___x_1054_ = lean_nat_dec_lt(v_a_1051_, v___x_1053_);
lean_dec(v___x_1053_);
if (v___x_1054_ == 0)
{
lean_object* v___x_1055_; 
v___x_1055_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_1055_;
}
else
{
lean_object* v___x_1056_; lean_object* v___x_1057_; 
v___x_1056_ = l_BitVec_setWidth(v_src_1050_, v_dst_1049_, v_a_1051_);
v___x_1057_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1057_, 0, v___x_1056_);
return v___x_1057_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast___boxed(lean_object* v_dst_1058_, lean_object* v_src_1059_, lean_object* v_a_1060_){
_start:
{
lean_object* v_res_1061_; 
v_res_1061_ = lp_z__air_ZAir_uIntCast(v_dst_1058_, v_src_1059_, v_a_1060_);
lean_dec(v_a_1060_);
lean_dec(v_src_1059_);
lean_dec(v_dst_1058_);
return v_res_1061_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc(lean_object* v_dst_1062_, lean_object* v_src_1063_, lean_object* v_a_1064_){
_start:
{
lean_object* v___x_1065_; lean_object* v___x_1066_; 
v___x_1065_ = l_BitVec_setWidth(v_src_1063_, v_dst_1062_, v_a_1064_);
v___x_1066_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1066_, 0, v___x_1065_);
return v___x_1066_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc___boxed(lean_object* v_dst_1067_, lean_object* v_src_1068_, lean_object* v_a_1069_){
_start:
{
lean_object* v_res_1070_; 
v_res_1070_ = lp_z__air_ZAir_trunc(v_dst_1067_, v_src_1068_, v_a_1069_);
lean_dec(v_a_1069_);
lean_dec(v_src_1068_);
lean_dec(v_dst_1067_);
return v_res_1070_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt(lean_object* v_dst_1071_, uint8_t v_b_1072_){
_start:
{
lean_object* v___y_1074_; 
if (v_b_1072_ == 0)
{
lean_object* v___x_1077_; 
v___x_1077_ = lean_unsigned_to_nat(0u);
v___y_1074_ = v___x_1077_;
goto v___jp_1073_;
}
else
{
lean_object* v___x_1078_; 
v___x_1078_ = lean_unsigned_to_nat(1u);
v___y_1074_ = v___x_1078_;
goto v___jp_1073_;
}
v___jp_1073_:
{
lean_object* v___x_1075_; lean_object* v___x_1076_; 
v___x_1075_ = l_BitVec_ofNat(v_dst_1071_, v___y_1074_);
v___x_1076_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1076_, 0, v___x_1075_);
return v___x_1076_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt___boxed(lean_object* v_dst_1079_, lean_object* v_b_1080_){
_start:
{
uint8_t v_b_boxed_1081_; lean_object* v_res_1082_; 
v_b_boxed_1081_ = lean_unbox(v_b_1080_);
v_res_1082_ = lp_z__air_ZAir_boolToInt(v_dst_1079_, v_b_boxed_1081_);
lean_dec(v_dst_1079_);
return v_res_1082_;
}
}
lean_object* initialize_Init(uint8_t builtin);
lean_object* initialize_Init(uint8_t builtin);
void lean_initialize_runtime_module();
static bool _G_initialized = false;
LEAN_EXPORT lean_object* initialize_z__air_ZAir_Semantics(uint8_t builtin) {
lean_object * res;
if (_G_initialized) return lean_io_result_mk_ok(lean_box(0));
_G_initialized = true;
lean_initialize_runtime_module();
res = initialize_Init(builtin);
if (lean_io_result_is_error(res)) return res;
lean_dec_ref(res);
res = initialize_Init(builtin);
if (lean_io_result_is_error(res)) return res;
lean_dec_ref(res);
return lean_io_result_mk_ok(lean_box(0));
}
#ifdef __cplusplus
}
#endif
