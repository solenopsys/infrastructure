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
lean_object* l_Repr_addAppParen(lean_object*, lean_object*);
uint8_t lean_nat_dec_le(lean_object*, lean_object*);
lean_object* lean_nat_add(lean_object*, lean_object*);
lean_object* lean_nat_pow(lean_object*, lean_object*);
lean_object* l_BitVec_add(lean_object*, lean_object*, lean_object*);
lean_object* l_BitVec_ofNat(lean_object*, lean_object*);
uint8_t lean_nat_dec_eq(lean_object*, lean_object*);
lean_object* l_BitVec_extractLsb_x27___redArg(lean_object*, lean_object*, lean_object*);
uint8_t lean_string_dec_eq(lean_object*, lean_object*);
lean_object* l_BitVec_sub(lean_object*, lean_object*, lean_object*);
lean_object* lean_obj_tag_nat(lean_object*);
lean_object* l_BitVec_setWidth(lean_object*, lean_object*, lean_object*);
lean_object* l_BitVec_sshiftRight(lean_object*, lean_object*, lean_object*);
lean_object* lean_nat_lor(lean_object*, lean_object*);
lean_object* lean_nat_lxor(lean_object*, lean_object*);
lean_object* l_String_quote(lean_object*);
lean_object* lean_int_add(lean_object*, lean_object*);
lean_object* lean_nat_land(lean_object*, lean_object*);
lean_object* lean_nat_mod(lean_object*, lean_object*);
lean_object* l_BitVec_append___redArg(lean_object*, lean_object*, lean_object*);
lean_object* l_BitVec_shiftLeft(lean_object*, lean_object*, lean_object*);
lean_object* lean_int_sub(lean_object*, lean_object*);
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
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfFuel_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfFuel_elim(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim(lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 21, .m_capacity = 21, .m_length = 20, .m_data = "ZAir.Fault.outOfFuel"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__0 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__0_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__0_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__1 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__1_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__2_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.outOfBounds"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__2 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__2_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__3_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__2_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__3 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__3_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__4_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.unreachable"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__4 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__4_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__5_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__4_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__5 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__5_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__6_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 21, .m_capacity = 21, .m_length = 20, .m_data = "ZAir.Fault.divByZero"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__6 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__6_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__7_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__6_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__7 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__7_value;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__8_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 20, .m_capacity = 20, .m_length = 19, .m_data = "ZAir.Fault.overflow"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__8 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__8_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__9_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__8_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__9 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__9_value;
static lean_once_cell_t lp_z__air_ZAir_instReprFault_repr___closed__10_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_instReprFault_repr___closed__10;
static lean_once_cell_t lp_z__air_ZAir_instReprFault_repr___closed__11_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_instReprFault_repr___closed__11;
static const lean_string_object lp_z__air_ZAir_instReprFault_repr___closed__12_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 23, .m_capacity = 23, .m_length = 22, .m_data = "ZAir.Fault.unsupported"};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__12 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__12_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__13_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__12_value)}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__13 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__13_value;
static const lean_ctor_object lp_z__air_ZAir_instReprFault_repr___closed__14_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__13_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprFault_repr___closed__14 = (const lean_object*)&lp_z__air_ZAir_instReprFault_repr___closed__14_value;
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
LEAN_EXPORT lean_object* lp_z__air_ZAir_lift___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_lift(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault___redArg(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_memAlloc___lam__0(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memAlloc___lam__0___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memAlloc(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrAdd(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrAdd___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrSub(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrSub___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_memLoadU8___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(3) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_memLoadU8___closed__0 = (const lean_object*)&lp_z__air_ZAir_memLoadU8___closed__0_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU8(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8___lam__0(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8___lam__0___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_memStoreU8___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(3) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_memStoreU8___closed__0 = (const lean_object*)&lp_z__air_ZAir_memStoreU8___closed__0_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8(lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_memLoadBool___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(3) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_memLoadBool___closed__0 = (const lean_object*)&lp_z__air_ZAir_memLoadBool___closed__0_value;
static lean_once_cell_t lp_z__air_ZAir_memLoadBool___closed__1_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadBool___closed__1;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadBool(lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_memStoreBool___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memStoreBool___closed__0;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreBool(lean_object*, uint8_t, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreBool___boxed(lean_object*, lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_memLoadU16___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU16___closed__0;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU16(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___lam__0(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___lam__0___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___boxed(lean_object*, lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_memLoadU32___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU32___closed__0;
static lean_once_cell_t lp_z__air_ZAir_memLoadU32___closed__1_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU32___closed__1;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU32(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32___lam__0(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32___lam__0___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32(lean_object*, lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_memLoadU64___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU64___closed__0;
static lean_once_cell_t lp_z__air_ZAir_memLoadU64___closed__1_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU64___closed__1;
static lean_once_cell_t lp_z__air_ZAir_memLoadU64___closed__2_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU64___closed__2;
static lean_once_cell_t lp_z__air_ZAir_memLoadU64___closed__3_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadU64___closed__3;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU64(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64___lam__0(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64___lam__0___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64(lean_object*, lean_object*, lean_object*);
static lean_once_cell_t lp_z__air_ZAir_memLoadSlice___closed__0_once = LEAN_ONCE_CELL_INITIALIZER;
static lean_object* lp_z__air_ZAir_memLoadSlice___closed__0;
static const lean_ctor_object lp_z__air_ZAir_memLoadSlice___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(3) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_memLoadSlice___closed__1 = (const lean_object*)&lp_z__air_ZAir_memLoadSlice___closed__1_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadSlice(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreSlice(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___redArg(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___redArg___boxed(lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___boxed(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_repeat_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_repeat_elim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_break_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_break_elim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ret_elim___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ret_elim(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_string_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 21, .m_capacity = 21, .m_length = 20, .m_data = "ZAir.LoopStep.repeat"};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__0 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__0_value;
static const lean_ctor_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__1_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__0_value)}};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__1 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__1_value;
static const lean_string_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__2_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 20, .m_capacity = 20, .m_length = 19, .m_data = "ZAir.LoopStep.break"};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__2 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__2_value;
static const lean_ctor_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__3_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__2_value)}};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__3 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__3_value;
static const lean_ctor_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__4_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__3_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__4 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__4_value;
static const lean_string_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__5_value = {.m_header = {.m_rc = 0, .m_cs_sz = 0, .m_other = 0, .m_tag = 249}, .m_size = 18, .m_capacity = 18, .m_length = 17, .m_data = "ZAir.LoopStep.ret"};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__5 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__5_value;
static const lean_ctor_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__6_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 3}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__5_value)}};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__6 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__6_value;
static const lean_ctor_object lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__7_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*2 + 0, .m_other = 2, .m_tag = 5}, .m_objs = {((lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__6_value),((lean_object*)(((size_t)(1) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__7 = (const lean_object*)&lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__7_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqLoopStep_beq___redArg(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep_beq___redArg___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqLoopStep_beq(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep_beq___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep___redArg(lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep_decEq(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep_decEq___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep___redArg(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep___redArg___boxed(lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep___boxed(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
static const lean_ctor_object lp_z__air_ZAir_loopFuel___redArg___closed__0_value = {.m_header = {.m_rc = 0, .m_cs_sz = sizeof(lean_ctor_object) + sizeof(void*)*1 + 0, .m_other = 1, .m_tag = 1}, .m_objs = {((lean_object*)(((size_t)(4) << 1) | 1))}};
static const lean_object* lp_z__air_ZAir_loopFuel___redArg___closed__0 = (const lean_object*)&lp_z__air_ZAir_loopFuel___redArg___closed__0_value;
LEAN_EXPORT lean_object* lp_z__air_ZAir_loopFuel___redArg(lean_object*, lean_object*, lean_object*);
LEAN_EXPORT lean_object* lp_z__air_ZAir_loopFuel(lean_object*, lean_object*, lean_object*, lean_object*, lean_object*);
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
if (lean_obj_tag(v_t_5_) == 5)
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
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfFuel_elim___redArg(lean_object* v_t_53_, lean_object* v_outOfFuel_54_){
_start:
{
lean_object* v___x_55_; 
v___x_55_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_53_, v_outOfFuel_54_);
return v___x_55_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_outOfFuel_elim(lean_object* v_motive_56_, lean_object* v_t_57_, lean_object* v_h_58_, lean_object* v_outOfFuel_59_){
_start:
{
lean_object* v___x_60_; 
v___x_60_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_57_, v_outOfFuel_59_);
return v___x_60_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim___redArg(lean_object* v_t_61_, lean_object* v_unsupported_62_){
_start:
{
lean_object* v___x_63_; 
v___x_63_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_61_, v_unsupported_62_);
return v___x_63_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Fault_unsupported_elim(lean_object* v_motive_64_, lean_object* v_t_65_, lean_object* v_h_66_, lean_object* v_unsupported_67_){
_start:
{
lean_object* v___x_68_; 
v___x_68_ = lp_z__air_ZAir_Fault_ctorElim___redArg(v_t_65_, v_unsupported_67_);
return v___x_68_;
}
}
static lean_object* _init_lp_z__air_ZAir_instReprFault_repr___closed__10(void){
_start:
{
lean_object* v___x_84_; lean_object* v___x_85_; 
v___x_84_ = lean_unsigned_to_nat(2u);
v___x_85_ = lean_nat_to_int(v___x_84_);
return v___x_85_;
}
}
static lean_object* _init_lp_z__air_ZAir_instReprFault_repr___closed__11(void){
_start:
{
lean_object* v___x_86_; lean_object* v___x_87_; 
v___x_86_ = lean_unsigned_to_nat(1u);
v___x_87_ = lean_nat_to_int(v___x_86_);
return v___x_87_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr(lean_object* v_x_94_, lean_object* v_prec_95_){
_start:
{
lean_object* v___y_97_; lean_object* v___y_104_; lean_object* v___y_111_; lean_object* v___y_118_; lean_object* v___y_125_; 
switch(lean_obj_tag(v_x_94_))
{
case 0:
{
lean_object* v___x_131_; uint8_t v___x_132_; 
v___x_131_ = lean_unsigned_to_nat(1024u);
v___x_132_ = lean_nat_dec_le(v___x_131_, v_prec_95_);
if (v___x_132_ == 0)
{
lean_object* v___x_133_; 
v___x_133_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_125_ = v___x_133_;
goto v___jp_124_;
}
else
{
lean_object* v___x_134_; 
v___x_134_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_125_ = v___x_134_;
goto v___jp_124_;
}
}
case 1:
{
lean_object* v___x_135_; uint8_t v___x_136_; 
v___x_135_ = lean_unsigned_to_nat(1024u);
v___x_136_ = lean_nat_dec_le(v___x_135_, v_prec_95_);
if (v___x_136_ == 0)
{
lean_object* v___x_137_; 
v___x_137_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_118_ = v___x_137_;
goto v___jp_117_;
}
else
{
lean_object* v___x_138_; 
v___x_138_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_118_ = v___x_138_;
goto v___jp_117_;
}
}
case 2:
{
lean_object* v___x_139_; uint8_t v___x_140_; 
v___x_139_ = lean_unsigned_to_nat(1024u);
v___x_140_ = lean_nat_dec_le(v___x_139_, v_prec_95_);
if (v___x_140_ == 0)
{
lean_object* v___x_141_; 
v___x_141_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_111_ = v___x_141_;
goto v___jp_110_;
}
else
{
lean_object* v___x_142_; 
v___x_142_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_111_ = v___x_142_;
goto v___jp_110_;
}
}
case 3:
{
lean_object* v___x_143_; uint8_t v___x_144_; 
v___x_143_ = lean_unsigned_to_nat(1024u);
v___x_144_ = lean_nat_dec_le(v___x_143_, v_prec_95_);
if (v___x_144_ == 0)
{
lean_object* v___x_145_; 
v___x_145_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_104_ = v___x_145_;
goto v___jp_103_;
}
else
{
lean_object* v___x_146_; 
v___x_146_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_104_ = v___x_146_;
goto v___jp_103_;
}
}
case 4:
{
lean_object* v___x_147_; uint8_t v___x_148_; 
v___x_147_ = lean_unsigned_to_nat(1024u);
v___x_148_ = lean_nat_dec_le(v___x_147_, v_prec_95_);
if (v___x_148_ == 0)
{
lean_object* v___x_149_; 
v___x_149_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_97_ = v___x_149_;
goto v___jp_96_;
}
else
{
lean_object* v___x_150_; 
v___x_150_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_97_ = v___x_150_;
goto v___jp_96_;
}
}
default: 
{
lean_object* v_tag_151_; lean_object* v___x_153_; uint8_t v_isShared_154_; uint8_t v_isSharedCheck_171_; 
v_tag_151_ = lean_ctor_get(v_x_94_, 0);
v_isSharedCheck_171_ = !lean_is_exclusive(v_x_94_);
if (v_isSharedCheck_171_ == 0)
{
v___x_153_ = v_x_94_;
v_isShared_154_ = v_isSharedCheck_171_;
goto v_resetjp_152_;
}
else
{
lean_inc(v_tag_151_);
lean_dec(v_x_94_);
v___x_153_ = lean_box(0);
v_isShared_154_ = v_isSharedCheck_171_;
goto v_resetjp_152_;
}
v_resetjp_152_:
{
lean_object* v___y_156_; lean_object* v___x_167_; uint8_t v___x_168_; 
v___x_167_ = lean_unsigned_to_nat(1024u);
v___x_168_ = lean_nat_dec_le(v___x_167_, v_prec_95_);
if (v___x_168_ == 0)
{
lean_object* v___x_169_; 
v___x_169_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_156_ = v___x_169_;
goto v___jp_155_;
}
else
{
lean_object* v___x_170_; 
v___x_170_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_156_ = v___x_170_;
goto v___jp_155_;
}
v___jp_155_:
{
lean_object* v___x_157_; lean_object* v___x_158_; lean_object* v___x_160_; 
v___x_157_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__14));
v___x_158_ = l_String_quote(v_tag_151_);
if (v_isShared_154_ == 0)
{
lean_ctor_set_tag(v___x_153_, 3);
lean_ctor_set(v___x_153_, 0, v___x_158_);
v___x_160_ = v___x_153_;
goto v_reusejp_159_;
}
else
{
lean_object* v_reuseFailAlloc_166_; 
v_reuseFailAlloc_166_ = lean_alloc_ctor(3, 1, 0);
lean_ctor_set(v_reuseFailAlloc_166_, 0, v___x_158_);
v___x_160_ = v_reuseFailAlloc_166_;
goto v_reusejp_159_;
}
v_reusejp_159_:
{
lean_object* v___x_161_; lean_object* v___x_162_; uint8_t v___x_163_; lean_object* v___x_164_; lean_object* v___x_165_; 
v___x_161_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_161_, 0, v___x_157_);
lean_ctor_set(v___x_161_, 1, v___x_160_);
lean_inc(v___y_156_);
v___x_162_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_162_, 0, v___y_156_);
lean_ctor_set(v___x_162_, 1, v___x_161_);
v___x_163_ = 0;
v___x_164_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_164_, 0, v___x_162_);
lean_ctor_set_uint8(v___x_164_, sizeof(void*)*1, v___x_163_);
v___x_165_ = l_Repr_addAppParen(v___x_164_, v_prec_95_);
return v___x_165_;
}
}
}
}
}
v___jp_96_:
{
lean_object* v___x_98_; lean_object* v___x_99_; uint8_t v___x_100_; lean_object* v___x_101_; lean_object* v___x_102_; 
v___x_98_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__1));
lean_inc(v___y_97_);
v___x_99_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_99_, 0, v___y_97_);
lean_ctor_set(v___x_99_, 1, v___x_98_);
v___x_100_ = 0;
v___x_101_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_101_, 0, v___x_99_);
lean_ctor_set_uint8(v___x_101_, sizeof(void*)*1, v___x_100_);
v___x_102_ = l_Repr_addAppParen(v___x_101_, v_prec_95_);
return v___x_102_;
}
v___jp_103_:
{
lean_object* v___x_105_; lean_object* v___x_106_; uint8_t v___x_107_; lean_object* v___x_108_; lean_object* v___x_109_; 
v___x_105_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__3));
lean_inc(v___y_104_);
v___x_106_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_106_, 0, v___y_104_);
lean_ctor_set(v___x_106_, 1, v___x_105_);
v___x_107_ = 0;
v___x_108_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_108_, 0, v___x_106_);
lean_ctor_set_uint8(v___x_108_, sizeof(void*)*1, v___x_107_);
v___x_109_ = l_Repr_addAppParen(v___x_108_, v_prec_95_);
return v___x_109_;
}
v___jp_110_:
{
lean_object* v___x_112_; lean_object* v___x_113_; uint8_t v___x_114_; lean_object* v___x_115_; lean_object* v___x_116_; 
v___x_112_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__5));
lean_inc(v___y_111_);
v___x_113_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_113_, 0, v___y_111_);
lean_ctor_set(v___x_113_, 1, v___x_112_);
v___x_114_ = 0;
v___x_115_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_115_, 0, v___x_113_);
lean_ctor_set_uint8(v___x_115_, sizeof(void*)*1, v___x_114_);
v___x_116_ = l_Repr_addAppParen(v___x_115_, v_prec_95_);
return v___x_116_;
}
v___jp_117_:
{
lean_object* v___x_119_; lean_object* v___x_120_; uint8_t v___x_121_; lean_object* v___x_122_; lean_object* v___x_123_; 
v___x_119_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__7));
lean_inc(v___y_118_);
v___x_120_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_120_, 0, v___y_118_);
lean_ctor_set(v___x_120_, 1, v___x_119_);
v___x_121_ = 0;
v___x_122_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_122_, 0, v___x_120_);
lean_ctor_set_uint8(v___x_122_, sizeof(void*)*1, v___x_121_);
v___x_123_ = l_Repr_addAppParen(v___x_122_, v_prec_95_);
return v___x_123_;
}
v___jp_124_:
{
lean_object* v___x_126_; lean_object* v___x_127_; uint8_t v___x_128_; lean_object* v___x_129_; lean_object* v___x_130_; 
v___x_126_ = ((lean_object*)(lp_z__air_ZAir_instReprFault_repr___closed__9));
lean_inc(v___y_125_);
v___x_127_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_127_, 0, v___y_125_);
lean_ctor_set(v___x_127_, 1, v___x_126_);
v___x_128_ = 0;
v___x_129_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_129_, 0, v___x_127_);
lean_ctor_set_uint8(v___x_129_, sizeof(void*)*1, v___x_128_);
v___x_130_ = l_Repr_addAppParen(v___x_129_, v_prec_95_);
return v___x_130_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprFault_repr___boxed(lean_object* v_x_172_, lean_object* v_prec_173_){
_start:
{
lean_object* v_res_174_; 
v_res_174_ = lp_z__air_ZAir_instReprFault_repr(v_x_172_, v_prec_173_);
lean_dec(v_prec_173_);
return v_res_174_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqFault_beq(lean_object* v_x_177_, lean_object* v_x_178_){
_start:
{
switch(lean_obj_tag(v_x_177_))
{
case 0:
{
if (lean_obj_tag(v_x_178_) == 0)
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
case 1:
{
if (lean_obj_tag(v_x_178_) == 1)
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
case 2:
{
if (lean_obj_tag(v_x_178_) == 2)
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
case 3:
{
if (lean_obj_tag(v_x_178_) == 3)
{
uint8_t v___x_185_; 
v___x_185_ = 1;
return v___x_185_;
}
else
{
uint8_t v___x_186_; 
v___x_186_ = 0;
return v___x_186_;
}
}
case 4:
{
if (lean_obj_tag(v_x_178_) == 4)
{
uint8_t v___x_187_; 
v___x_187_ = 1;
return v___x_187_;
}
else
{
uint8_t v___x_188_; 
v___x_188_ = 0;
return v___x_188_;
}
}
default: 
{
if (lean_obj_tag(v_x_178_) == 5)
{
lean_object* v_tag_189_; lean_object* v_tag_190_; uint8_t v___x_191_; 
v_tag_189_ = lean_ctor_get(v_x_177_, 0);
v_tag_190_ = lean_ctor_get(v_x_178_, 0);
v___x_191_ = lean_string_dec_eq(v_tag_189_, v_tag_190_);
return v___x_191_;
}
else
{
uint8_t v___x_192_; 
v___x_192_ = 0;
return v___x_192_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqFault_beq___boxed(lean_object* v_x_193_, lean_object* v_x_194_){
_start:
{
uint8_t v_res_195_; lean_object* v_r_196_; 
v_res_195_ = lp_z__air_ZAir_instBEqFault_beq(v_x_193_, v_x_194_);
lean_dec(v_x_194_);
lean_dec(v_x_193_);
v_r_196_ = lean_box(v_res_195_);
return v_r_196_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault_decEq(lean_object* v_x_199_, lean_object* v_x_200_){
_start:
{
switch(lean_obj_tag(v_x_199_))
{
case 0:
{
if (lean_obj_tag(v_x_200_) == 0)
{
uint8_t v___x_201_; 
v___x_201_ = 1;
return v___x_201_;
}
else
{
uint8_t v___x_202_; 
v___x_202_ = 0;
return v___x_202_;
}
}
case 1:
{
if (lean_obj_tag(v_x_200_) == 1)
{
uint8_t v___x_203_; 
v___x_203_ = 1;
return v___x_203_;
}
else
{
uint8_t v___x_204_; 
v___x_204_ = 0;
return v___x_204_;
}
}
case 2:
{
if (lean_obj_tag(v_x_200_) == 2)
{
uint8_t v___x_205_; 
v___x_205_ = 1;
return v___x_205_;
}
else
{
uint8_t v___x_206_; 
v___x_206_ = 0;
return v___x_206_;
}
}
case 3:
{
if (lean_obj_tag(v_x_200_) == 3)
{
uint8_t v___x_207_; 
v___x_207_ = 1;
return v___x_207_;
}
else
{
uint8_t v___x_208_; 
v___x_208_ = 0;
return v___x_208_;
}
}
case 4:
{
if (lean_obj_tag(v_x_200_) == 4)
{
uint8_t v___x_209_; 
v___x_209_ = 1;
return v___x_209_;
}
else
{
uint8_t v___x_210_; 
v___x_210_ = 0;
return v___x_210_;
}
}
default: 
{
if (lean_obj_tag(v_x_200_) == 5)
{
lean_object* v_tag_211_; lean_object* v_tag_212_; uint8_t v___x_213_; 
v_tag_211_ = lean_ctor_get(v_x_199_, 0);
v_tag_212_ = lean_ctor_get(v_x_200_, 0);
v___x_213_ = lean_string_dec_eq(v_tag_211_, v_tag_212_);
return v___x_213_;
}
else
{
uint8_t v___x_214_; 
v___x_214_ = 0;
return v___x_214_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault_decEq___boxed(lean_object* v_x_215_, lean_object* v_x_216_){
_start:
{
uint8_t v_res_217_; lean_object* v_r_218_; 
v_res_217_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_x_215_, v_x_216_);
lean_dec(v_x_216_);
lean_dec(v_x_215_);
v_r_218_ = lean_box(v_res_217_);
return v_r_218_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqFault(lean_object* v_x_219_, lean_object* v_x_220_){
_start:
{
uint8_t v___x_221_; 
v___x_221_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_x_219_, v_x_220_);
return v___x_221_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqFault___boxed(lean_object* v_x_222_, lean_object* v_x_223_){
_start:
{
uint8_t v_res_224_; lean_object* v_r_225_; 
v_res_224_ = lp_z__air_ZAir_instDecidableEqFault(v_x_222_, v_x_223_);
lean_dec(v_x_223_);
lean_dec(v_x_222_);
v_r_225_ = lean_box(v_res_224_);
return v_r_225_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg(lean_object* v_x_226_){
_start:
{
lean_object* v___x_227_; 
v___x_227_ = lean_obj_tag_nat(v_x_226_);
return v___x_227_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___redArg___boxed(lean_object* v_x_228_){
_start:
{
lean_object* v_res_229_; 
v_res_229_ = lp_z__air_ZAir_Result_ctorIdx___impl___redArg(v_x_228_);
lean_dec_ref(v_x_228_);
return v_res_229_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl(lean_object* v_00_u03b1_230_, lean_object* v_x_231_){
_start:
{
lean_object* v___x_232_; 
v___x_232_ = lean_obj_tag_nat(v_x_231_);
return v___x_232_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorIdx___impl___boxed(lean_object* v_00_u03b1_233_, lean_object* v_x_234_){
_start:
{
lean_object* v_res_235_; 
v_res_235_ = lp_z__air_ZAir_Result_ctorIdx___impl(v_00_u03b1_233_, v_x_234_);
lean_dec_ref(v_x_234_);
return v_res_235_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___redArg(lean_object* v_t_236_, lean_object* v_k_237_){
_start:
{
lean_object* v_val_238_; lean_object* v___x_239_; 
v_val_238_ = lean_ctor_get(v_t_236_, 0);
lean_inc(v_val_238_);
lean_dec_ref(v_t_236_);
v___x_239_ = lean_apply_1(v_k_237_, v_val_238_);
return v___x_239_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim(lean_object* v_00_u03b1_240_, lean_object* v_motive_241_, lean_object* v_ctorIdx_242_, lean_object* v_t_243_, lean_object* v_h_244_, lean_object* v_k_245_){
_start:
{
lean_object* v___x_246_; 
v___x_246_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_243_, v_k_245_);
return v___x_246_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ctorElim___boxed(lean_object* v_00_u03b1_247_, lean_object* v_motive_248_, lean_object* v_ctorIdx_249_, lean_object* v_t_250_, lean_object* v_h_251_, lean_object* v_k_252_){
_start:
{
lean_object* v_res_253_; 
v_res_253_ = lp_z__air_ZAir_Result_ctorElim(v_00_u03b1_247_, v_motive_248_, v_ctorIdx_249_, v_t_250_, v_h_251_, v_k_252_);
lean_dec(v_ctorIdx_249_);
return v_res_253_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim___redArg(lean_object* v_t_254_, lean_object* v_ok_255_){
_start:
{
lean_object* v___x_256_; 
v___x_256_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_254_, v_ok_255_);
return v___x_256_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_ok_elim(lean_object* v_00_u03b1_257_, lean_object* v_motive_258_, lean_object* v_t_259_, lean_object* v_h_260_, lean_object* v_ok_261_){
_start:
{
lean_object* v___x_262_; 
v___x_262_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_259_, v_ok_261_);
return v___x_262_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim___redArg(lean_object* v_t_263_, lean_object* v_fault_264_){
_start:
{
lean_object* v___x_265_; 
v___x_265_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_263_, v_fault_264_);
return v___x_265_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_Result_fault_elim(lean_object* v_00_u03b1_266_, lean_object* v_motive_267_, lean_object* v_t_268_, lean_object* v_h_269_, lean_object* v_fault_270_){
_start:
{
lean_object* v___x_271_; 
v___x_271_ = lp_z__air_ZAir_Result_ctorElim___redArg(v_t_268_, v_fault_270_);
return v___x_271_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg(lean_object* v_inst_284_, lean_object* v_x_285_, lean_object* v_prec_286_){
_start:
{
if (lean_obj_tag(v_x_285_) == 0)
{
lean_object* v_val_287_; lean_object* v___y_289_; lean_object* v___x_298_; uint8_t v___x_299_; 
v_val_287_ = lean_ctor_get(v_x_285_, 0);
lean_inc(v_val_287_);
lean_dec_ref_known(v_x_285_, 1);
v___x_298_ = lean_unsigned_to_nat(1024u);
v___x_299_ = lean_nat_dec_le(v___x_298_, v_prec_286_);
if (v___x_299_ == 0)
{
lean_object* v___x_300_; 
v___x_300_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_289_ = v___x_300_;
goto v___jp_288_;
}
else
{
lean_object* v___x_301_; 
v___x_301_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_289_ = v___x_301_;
goto v___jp_288_;
}
v___jp_288_:
{
lean_object* v___x_290_; lean_object* v___x_291_; lean_object* v___x_292_; lean_object* v___x_293_; lean_object* v___x_294_; uint8_t v___x_295_; lean_object* v___x_296_; lean_object* v___x_297_; 
v___x_290_ = ((lean_object*)(lp_z__air_ZAir_instReprResult_repr___redArg___closed__2));
v___x_291_ = lean_unsigned_to_nat(1024u);
v___x_292_ = lean_apply_2(v_inst_284_, v_val_287_, v___x_291_);
v___x_293_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_293_, 0, v___x_290_);
lean_ctor_set(v___x_293_, 1, v___x_292_);
lean_inc(v___y_289_);
v___x_294_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_294_, 0, v___y_289_);
lean_ctor_set(v___x_294_, 1, v___x_293_);
v___x_295_ = 0;
v___x_296_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_296_, 0, v___x_294_);
lean_ctor_set_uint8(v___x_296_, sizeof(void*)*1, v___x_295_);
v___x_297_ = l_Repr_addAppParen(v___x_296_, v_prec_286_);
return v___x_297_;
}
}
else
{
lean_object* v_f_302_; lean_object* v___y_304_; lean_object* v___x_313_; uint8_t v___x_314_; 
lean_dec_ref(v_inst_284_);
v_f_302_ = lean_ctor_get(v_x_285_, 0);
lean_inc(v_f_302_);
lean_dec_ref_known(v_x_285_, 1);
v___x_313_ = lean_unsigned_to_nat(1024u);
v___x_314_ = lean_nat_dec_le(v___x_313_, v_prec_286_);
if (v___x_314_ == 0)
{
lean_object* v___x_315_; 
v___x_315_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_304_ = v___x_315_;
goto v___jp_303_;
}
else
{
lean_object* v___x_316_; 
v___x_316_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_304_ = v___x_316_;
goto v___jp_303_;
}
v___jp_303_:
{
lean_object* v___x_305_; lean_object* v___x_306_; lean_object* v___x_307_; lean_object* v___x_308_; lean_object* v___x_309_; uint8_t v___x_310_; lean_object* v___x_311_; lean_object* v___x_312_; 
v___x_305_ = ((lean_object*)(lp_z__air_ZAir_instReprResult_repr___redArg___closed__5));
v___x_306_ = lean_unsigned_to_nat(1024u);
v___x_307_ = lp_z__air_ZAir_instReprFault_repr(v_f_302_, v___x_306_);
v___x_308_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_308_, 0, v___x_305_);
lean_ctor_set(v___x_308_, 1, v___x_307_);
lean_inc(v___y_304_);
v___x_309_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_309_, 0, v___y_304_);
lean_ctor_set(v___x_309_, 1, v___x_308_);
v___x_310_ = 0;
v___x_311_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_311_, 0, v___x_309_);
lean_ctor_set_uint8(v___x_311_, sizeof(void*)*1, v___x_310_);
v___x_312_ = l_Repr_addAppParen(v___x_311_, v_prec_286_);
return v___x_312_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___redArg___boxed(lean_object* v_inst_317_, lean_object* v_x_318_, lean_object* v_prec_319_){
_start:
{
lean_object* v_res_320_; 
v_res_320_ = lp_z__air_ZAir_instReprResult_repr___redArg(v_inst_317_, v_x_318_, v_prec_319_);
lean_dec(v_prec_319_);
return v_res_320_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr(lean_object* v_00_u03b1_321_, lean_object* v_inst_322_, lean_object* v_x_323_, lean_object* v_prec_324_){
_start:
{
lean_object* v___x_325_; 
v___x_325_ = lp_z__air_ZAir_instReprResult_repr___redArg(v_inst_322_, v_x_323_, v_prec_324_);
return v___x_325_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult_repr___boxed(lean_object* v_00_u03b1_326_, lean_object* v_inst_327_, lean_object* v_x_328_, lean_object* v_prec_329_){
_start:
{
lean_object* v_res_330_; 
v_res_330_ = lp_z__air_ZAir_instReprResult_repr(v_00_u03b1_326_, v_inst_327_, v_x_328_, v_prec_329_);
lean_dec(v_prec_329_);
return v_res_330_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult___redArg(lean_object* v_inst_331_){
_start:
{
lean_object* v___x_332_; 
v___x_332_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprResult_repr___boxed), 4, 2);
lean_closure_set(v___x_332_, 0, lean_box(0));
lean_closure_set(v___x_332_, 1, v_inst_331_);
return v___x_332_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprResult(lean_object* v_00_u03b1_333_, lean_object* v_inst_334_){
_start:
{
lean_object* v___x_335_; 
v___x_335_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprResult_repr___boxed), 4, 2);
lean_closure_set(v___x_335_, 0, lean_box(0));
lean_closure_set(v___x_335_, 1, v_inst_334_);
return v___x_335_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq___redArg(lean_object* v_inst_336_, lean_object* v_x_337_, lean_object* v_x_338_){
_start:
{
if (lean_obj_tag(v_x_337_) == 0)
{
if (lean_obj_tag(v_x_338_) == 0)
{
lean_object* v_val_339_; lean_object* v_val_340_; lean_object* v___x_341_; uint8_t v___x_342_; 
v_val_339_ = lean_ctor_get(v_x_337_, 0);
lean_inc(v_val_339_);
lean_dec_ref_known(v_x_337_, 1);
v_val_340_ = lean_ctor_get(v_x_338_, 0);
lean_inc(v_val_340_);
lean_dec_ref_known(v_x_338_, 1);
v___x_341_ = lean_apply_2(v_inst_336_, v_val_339_, v_val_340_);
v___x_342_ = lean_unbox(v___x_341_);
return v___x_342_;
}
else
{
uint8_t v___x_343_; 
lean_dec_ref_known(v_x_337_, 1);
lean_dec_ref(v_x_338_);
lean_dec_ref(v_inst_336_);
v___x_343_ = 0;
return v___x_343_;
}
}
else
{
lean_dec_ref(v_inst_336_);
if (lean_obj_tag(v_x_338_) == 1)
{
lean_object* v_f_344_; lean_object* v_f_345_; uint8_t v___x_346_; 
v_f_344_ = lean_ctor_get(v_x_337_, 0);
lean_inc(v_f_344_);
lean_dec_ref_known(v_x_337_, 1);
v_f_345_ = lean_ctor_get(v_x_338_, 0);
lean_inc(v_f_345_);
lean_dec_ref_known(v_x_338_, 1);
v___x_346_ = lp_z__air_ZAir_instBEqFault_beq(v_f_344_, v_f_345_);
lean_dec(v_f_345_);
lean_dec(v_f_344_);
return v___x_346_;
}
else
{
uint8_t v___x_347_; 
lean_dec_ref_known(v_x_337_, 1);
lean_dec_ref(v_x_338_);
v___x_347_ = 0;
return v___x_347_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___redArg___boxed(lean_object* v_inst_348_, lean_object* v_x_349_, lean_object* v_x_350_){
_start:
{
uint8_t v_res_351_; lean_object* v_r_352_; 
v_res_351_ = lp_z__air_ZAir_instBEqResult_beq___redArg(v_inst_348_, v_x_349_, v_x_350_);
v_r_352_ = lean_box(v_res_351_);
return v_r_352_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqResult_beq(lean_object* v_00_u03b1_353_, lean_object* v_inst_354_, lean_object* v_x_355_, lean_object* v_x_356_){
_start:
{
uint8_t v___x_357_; 
v___x_357_ = lp_z__air_ZAir_instBEqResult_beq___redArg(v_inst_354_, v_x_355_, v_x_356_);
return v___x_357_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult_beq___boxed(lean_object* v_00_u03b1_358_, lean_object* v_inst_359_, lean_object* v_x_360_, lean_object* v_x_361_){
_start:
{
uint8_t v_res_362_; lean_object* v_r_363_; 
v_res_362_ = lp_z__air_ZAir_instBEqResult_beq(v_00_u03b1_358_, v_inst_359_, v_x_360_, v_x_361_);
v_r_363_ = lean_box(v_res_362_);
return v_r_363_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult___redArg(lean_object* v_inst_364_){
_start:
{
lean_object* v___x_365_; 
v___x_365_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqResult_beq___boxed), 4, 2);
lean_closure_set(v___x_365_, 0, lean_box(0));
lean_closure_set(v___x_365_, 1, v_inst_364_);
return v___x_365_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqResult(lean_object* v_00_u03b1_366_, lean_object* v_inst_367_){
_start:
{
lean_object* v___x_368_; 
v___x_368_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqResult_beq___boxed), 4, 2);
lean_closure_set(v___x_368_, 0, lean_box(0));
lean_closure_set(v___x_368_, 1, v_inst_367_);
return v___x_368_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(lean_object* v_inst_369_, lean_object* v_x_370_, lean_object* v_x_371_){
_start:
{
if (lean_obj_tag(v_x_370_) == 0)
{
if (lean_obj_tag(v_x_371_) == 0)
{
lean_object* v_val_372_; lean_object* v_val_373_; lean_object* v___x_374_; uint8_t v___x_375_; 
v_val_372_ = lean_ctor_get(v_x_370_, 0);
lean_inc(v_val_372_);
lean_dec_ref_known(v_x_370_, 1);
v_val_373_ = lean_ctor_get(v_x_371_, 0);
lean_inc(v_val_373_);
lean_dec_ref_known(v_x_371_, 1);
v___x_374_ = lean_apply_2(v_inst_369_, v_val_372_, v_val_373_);
v___x_375_ = lean_unbox(v___x_374_);
return v___x_375_;
}
else
{
uint8_t v___x_376_; 
lean_dec_ref_known(v_x_371_, 1);
lean_dec_ref_known(v_x_370_, 1);
lean_dec_ref(v_inst_369_);
v___x_376_ = 0;
return v___x_376_;
}
}
else
{
lean_dec_ref(v_inst_369_);
if (lean_obj_tag(v_x_371_) == 0)
{
uint8_t v___x_377_; 
lean_dec_ref_known(v_x_371_, 1);
lean_dec_ref_known(v_x_370_, 1);
v___x_377_ = 0;
return v___x_377_;
}
else
{
lean_object* v_f_378_; lean_object* v_f_379_; uint8_t v___x_380_; 
v_f_378_ = lean_ctor_get(v_x_370_, 0);
lean_inc(v_f_378_);
lean_dec_ref_known(v_x_370_, 1);
v_f_379_ = lean_ctor_get(v_x_371_, 0);
lean_inc(v_f_379_);
lean_dec_ref_known(v_x_371_, 1);
v___x_380_ = lp_z__air_ZAir_instDecidableEqFault_decEq(v_f_378_, v_f_379_);
lean_dec(v_f_379_);
lean_dec(v_f_378_);
return v___x_380_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___redArg___boxed(lean_object* v_inst_381_, lean_object* v_x_382_, lean_object* v_x_383_){
_start:
{
uint8_t v_res_384_; lean_object* v_r_385_; 
v_res_384_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_381_, v_x_382_, v_x_383_);
v_r_385_ = lean_box(v_res_384_);
return v_r_385_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult_decEq(lean_object* v_00_u03b1_386_, lean_object* v_inst_387_, lean_object* v_x_388_, lean_object* v_x_389_){
_start:
{
uint8_t v___x_390_; 
v___x_390_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_387_, v_x_388_, v_x_389_);
return v___x_390_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult_decEq___boxed(lean_object* v_00_u03b1_391_, lean_object* v_inst_392_, lean_object* v_x_393_, lean_object* v_x_394_){
_start:
{
uint8_t v_res_395_; lean_object* v_r_396_; 
v_res_395_ = lp_z__air_ZAir_instDecidableEqResult_decEq(v_00_u03b1_391_, v_inst_392_, v_x_393_, v_x_394_);
v_r_396_ = lean_box(v_res_395_);
return v_r_396_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult___redArg(lean_object* v_inst_397_, lean_object* v_x_398_, lean_object* v_x_399_){
_start:
{
uint8_t v___x_400_; 
v___x_400_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_397_, v_x_398_, v_x_399_);
return v___x_400_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___redArg___boxed(lean_object* v_inst_401_, lean_object* v_x_402_, lean_object* v_x_403_){
_start:
{
uint8_t v_res_404_; lean_object* v_r_405_; 
v_res_404_ = lp_z__air_ZAir_instDecidableEqResult___redArg(v_inst_401_, v_x_402_, v_x_403_);
v_r_405_ = lean_box(v_res_404_);
return v_r_405_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqResult(lean_object* v_00_u03b1_406_, lean_object* v_inst_407_, lean_object* v_x_408_, lean_object* v_x_409_){
_start:
{
uint8_t v___x_410_; 
v___x_410_ = lp_z__air_ZAir_instDecidableEqResult_decEq___redArg(v_inst_407_, v_x_408_, v_x_409_);
return v___x_410_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqResult___boxed(lean_object* v_00_u03b1_411_, lean_object* v_inst_412_, lean_object* v_x_413_, lean_object* v_x_414_){
_start:
{
uint8_t v_res_415_; lean_object* v_r_416_; 
v_res_415_ = lp_z__air_ZAir_instDecidableEqResult(v_00_u03b1_411_, v_inst_412_, v_x_413_, v_x_414_);
v_r_416_ = lean_box(v_res_415_);
return v_r_416_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__0(lean_object* v_00_u03b1_417_, lean_object* v_00_u03b2_418_, lean_object* v_f_419_, lean_object* v_x_420_){
_start:
{
if (lean_obj_tag(v_x_420_) == 0)
{
lean_object* v_val_421_; lean_object* v___x_423_; uint8_t v_isShared_424_; uint8_t v_isSharedCheck_429_; 
v_val_421_ = lean_ctor_get(v_x_420_, 0);
v_isSharedCheck_429_ = !lean_is_exclusive(v_x_420_);
if (v_isSharedCheck_429_ == 0)
{
v___x_423_ = v_x_420_;
v_isShared_424_ = v_isSharedCheck_429_;
goto v_resetjp_422_;
}
else
{
lean_inc(v_val_421_);
lean_dec(v_x_420_);
v___x_423_ = lean_box(0);
v_isShared_424_ = v_isSharedCheck_429_;
goto v_resetjp_422_;
}
v_resetjp_422_:
{
lean_object* v___x_425_; lean_object* v___x_427_; 
v___x_425_ = lean_apply_1(v_f_419_, v_val_421_);
if (v_isShared_424_ == 0)
{
lean_ctor_set(v___x_423_, 0, v___x_425_);
v___x_427_ = v___x_423_;
goto v_reusejp_426_;
}
else
{
lean_object* v_reuseFailAlloc_428_; 
v_reuseFailAlloc_428_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_428_, 0, v___x_425_);
v___x_427_ = v_reuseFailAlloc_428_;
goto v_reusejp_426_;
}
v_reusejp_426_:
{
return v___x_427_;
}
}
}
else
{
lean_object* v_f_430_; lean_object* v___x_432_; uint8_t v_isShared_433_; uint8_t v_isSharedCheck_437_; 
lean_dec(v_f_419_);
v_f_430_ = lean_ctor_get(v_x_420_, 0);
v_isSharedCheck_437_ = !lean_is_exclusive(v_x_420_);
if (v_isSharedCheck_437_ == 0)
{
v___x_432_ = v_x_420_;
v_isShared_433_ = v_isSharedCheck_437_;
goto v_resetjp_431_;
}
else
{
lean_inc(v_f_430_);
lean_dec(v_x_420_);
v___x_432_ = lean_box(0);
v_isShared_433_ = v_isSharedCheck_437_;
goto v_resetjp_431_;
}
v_resetjp_431_:
{
lean_object* v___x_435_; 
if (v_isShared_433_ == 0)
{
v___x_435_ = v___x_432_;
goto v_reusejp_434_;
}
else
{
lean_object* v_reuseFailAlloc_436_; 
v_reuseFailAlloc_436_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_436_, 0, v_f_430_);
v___x_435_ = v_reuseFailAlloc_436_;
goto v_reusejp_434_;
}
v_reusejp_434_:
{
return v___x_435_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__1(lean_object* v_00_u03b1_438_, lean_object* v_00_u03b2_439_, lean_object* v___y_440_, lean_object* v___y_441_){
_start:
{
if (lean_obj_tag(v___y_441_) == 0)
{
lean_object* v___x_443_; uint8_t v_isShared_444_; uint8_t v_isSharedCheck_448_; 
v_isSharedCheck_448_ = !lean_is_exclusive(v___y_441_);
if (v_isSharedCheck_448_ == 0)
{
lean_object* v_unused_449_; 
v_unused_449_ = lean_ctor_get(v___y_441_, 0);
lean_dec(v_unused_449_);
v___x_443_ = v___y_441_;
v_isShared_444_ = v_isSharedCheck_448_;
goto v_resetjp_442_;
}
else
{
lean_dec(v___y_441_);
v___x_443_ = lean_box(0);
v_isShared_444_ = v_isSharedCheck_448_;
goto v_resetjp_442_;
}
v_resetjp_442_:
{
lean_object* v___x_446_; 
if (v_isShared_444_ == 0)
{
lean_ctor_set(v___x_443_, 0, v___y_440_);
v___x_446_ = v___x_443_;
goto v_reusejp_445_;
}
else
{
lean_object* v_reuseFailAlloc_447_; 
v_reuseFailAlloc_447_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_447_, 0, v___y_440_);
v___x_446_ = v_reuseFailAlloc_447_;
goto v_reusejp_445_;
}
v_reusejp_445_:
{
return v___x_446_;
}
}
}
else
{
lean_object* v_f_450_; lean_object* v___x_452_; uint8_t v_isShared_453_; uint8_t v_isSharedCheck_457_; 
lean_dec(v___y_440_);
v_f_450_ = lean_ctor_get(v___y_441_, 0);
v_isSharedCheck_457_ = !lean_is_exclusive(v___y_441_);
if (v_isSharedCheck_457_ == 0)
{
v___x_452_ = v___y_441_;
v_isShared_453_ = v_isSharedCheck_457_;
goto v_resetjp_451_;
}
else
{
lean_inc(v_f_450_);
lean_dec(v___y_441_);
v___x_452_ = lean_box(0);
v_isShared_453_ = v_isSharedCheck_457_;
goto v_resetjp_451_;
}
v_resetjp_451_:
{
lean_object* v___x_455_; 
if (v_isShared_453_ == 0)
{
v___x_455_ = v___x_452_;
goto v_reusejp_454_;
}
else
{
lean_object* v_reuseFailAlloc_456_; 
v_reuseFailAlloc_456_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_456_, 0, v_f_450_);
v___x_455_ = v_reuseFailAlloc_456_;
goto v_reusejp_454_;
}
v_reusejp_454_:
{
return v___x_455_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__2(lean_object* v_00_u03b1_458_, lean_object* v___y_459_){
_start:
{
lean_object* v___x_460_; 
v___x_460_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_460_, 0, v___y_459_);
return v___x_460_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__3(lean_object* v_00_u03b1_461_, lean_object* v_00_u03b2_462_, lean_object* v_r_463_, lean_object* v_k_464_){
_start:
{
if (lean_obj_tag(v_r_463_) == 0)
{
lean_object* v_val_465_; lean_object* v___x_466_; 
v_val_465_ = lean_ctor_get(v_r_463_, 0);
lean_inc(v_val_465_);
lean_dec_ref_known(v_r_463_, 1);
v___x_466_ = lean_apply_1(v_k_464_, v_val_465_);
return v___x_466_;
}
else
{
lean_object* v_f_467_; lean_object* v___x_469_; uint8_t v_isShared_470_; uint8_t v_isSharedCheck_474_; 
lean_dec_ref(v_k_464_);
v_f_467_ = lean_ctor_get(v_r_463_, 0);
v_isSharedCheck_474_ = !lean_is_exclusive(v_r_463_);
if (v_isSharedCheck_474_ == 0)
{
v___x_469_ = v_r_463_;
v_isShared_470_ = v_isSharedCheck_474_;
goto v_resetjp_468_;
}
else
{
lean_inc(v_f_467_);
lean_dec(v_r_463_);
v___x_469_ = lean_box(0);
v_isShared_470_ = v_isSharedCheck_474_;
goto v_resetjp_468_;
}
v_resetjp_468_:
{
lean_object* v___x_472_; 
if (v_isShared_470_ == 0)
{
v___x_472_ = v___x_469_;
goto v_reusejp_471_;
}
else
{
lean_object* v_reuseFailAlloc_473_; 
v_reuseFailAlloc_473_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_473_, 0, v_f_467_);
v___x_472_ = v_reuseFailAlloc_473_;
goto v_reusejp_471_;
}
v_reusejp_471_:
{
return v___x_472_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__4(lean_object* v___y_475_){
_start:
{
lean_object* v___x_476_; 
v___x_476_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_476_, 0, v___y_475_);
return v___x_476_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__5(lean_object* v_x_477_, lean_object* v___f_478_, lean_object* v___f_479_, lean_object* v_y_480_){
_start:
{
lean_object* v___x_481_; lean_object* v___x_482_; lean_object* v___x_483_; lean_object* v___x_484_; 
v___x_481_ = lean_box(0);
v___x_482_ = lean_apply_1(v_x_477_, v___x_481_);
v___x_483_ = lean_alloc_closure((void*)(l_Function_comp), 6, 5);
lean_closure_set(v___x_483_, 0, lean_box(0));
lean_closure_set(v___x_483_, 1, lean_box(0));
lean_closure_set(v___x_483_, 2, lean_box(0));
lean_closure_set(v___x_483_, 3, v___f_478_);
lean_closure_set(v___x_483_, 4, v_y_480_);
v___x_484_ = lean_apply_4(v___f_479_, lean_box(0), lean_box(0), v___x_482_, v___x_483_);
return v___x_484_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__6(lean_object* v___f_485_, lean_object* v___f_486_, lean_object* v_00_u03b1_487_, lean_object* v_00_u03b2_488_, lean_object* v_f_489_, lean_object* v_x_490_){
_start:
{
lean_object* v___f_491_; lean_object* v___x_492_; 
lean_inc_ref(v___f_486_);
v___f_491_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__5), 4, 3);
lean_closure_set(v___f_491_, 0, v_x_490_);
lean_closure_set(v___f_491_, 1, v___f_485_);
lean_closure_set(v___f_491_, 2, v___f_486_);
v___x_492_ = lean_apply_4(v___f_486_, lean_box(0), lean_box(0), v_f_489_, v___f_491_);
return v___x_492_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8(lean_object* v_a_493_, lean_object* v_x_494_){
_start:
{
lean_object* v___x_495_; 
v___x_495_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_495_, 0, v_a_493_);
return v___x_495_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__8___boxed(lean_object* v_a_496_, lean_object* v_x_497_){
_start:
{
lean_object* v_res_498_; 
v_res_498_ = lp_z__air_ZAir_instMonadResult___lam__8(v_a_496_, v_x_497_);
lean_dec(v_x_497_);
return v_res_498_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__7(lean_object* v_y_499_, lean_object* v___f_500_, lean_object* v_a_501_){
_start:
{
lean_object* v___f_502_; lean_object* v___x_503_; lean_object* v___x_504_; lean_object* v___x_505_; 
v___f_502_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__8___boxed), 2, 1);
lean_closure_set(v___f_502_, 0, v_a_501_);
v___x_503_ = lean_box(0);
v___x_504_ = lean_apply_1(v_y_499_, v___x_503_);
v___x_505_ = lean_apply_4(v___f_500_, lean_box(0), lean_box(0), v___x_504_, v___f_502_);
return v___x_505_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__9(lean_object* v___f_506_, lean_object* v_00_u03b1_507_, lean_object* v_00_u03b2_508_, lean_object* v_x_509_, lean_object* v_y_510_){
_start:
{
lean_object* v___f_511_; lean_object* v___x_512_; 
lean_inc_ref(v___f_506_);
v___f_511_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instMonadResult___lam__7), 3, 2);
lean_closure_set(v___f_511_, 0, v_y_510_);
lean_closure_set(v___f_511_, 1, v___f_506_);
v___x_512_ = lean_apply_4(v___f_506_, lean_box(0), lean_box(0), v_x_509_, v___f_511_);
return v___x_512_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instMonadResult___lam__10(lean_object* v_00_u03b1_513_, lean_object* v_00_u03b2_514_, lean_object* v_x_515_, lean_object* v_y_516_){
_start:
{
if (lean_obj_tag(v_x_515_) == 0)
{
lean_object* v___x_517_; lean_object* v___x_518_; 
lean_dec_ref_known(v_x_515_, 1);
v___x_517_ = lean_box(0);
v___x_518_ = lean_apply_1(v_y_516_, v___x_517_);
return v___x_518_;
}
else
{
lean_object* v_f_519_; lean_object* v___x_521_; uint8_t v_isShared_522_; uint8_t v_isSharedCheck_526_; 
lean_dec_ref(v_y_516_);
v_f_519_ = lean_ctor_get(v_x_515_, 0);
v_isSharedCheck_526_ = !lean_is_exclusive(v_x_515_);
if (v_isSharedCheck_526_ == 0)
{
v___x_521_ = v_x_515_;
v_isShared_522_ = v_isSharedCheck_526_;
goto v_resetjp_520_;
}
else
{
lean_inc(v_f_519_);
lean_dec(v_x_515_);
v___x_521_ = lean_box(0);
v_isShared_522_ = v_isSharedCheck_526_;
goto v_resetjp_520_;
}
v_resetjp_520_:
{
lean_object* v___x_524_; 
if (v_isShared_522_ == 0)
{
v___x_524_ = v___x_521_;
goto v_reusejp_523_;
}
else
{
lean_object* v_reuseFailAlloc_525_; 
v_reuseFailAlloc_525_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_525_, 0, v_f_519_);
v___x_524_ = v_reuseFailAlloc_525_;
goto v_reusejp_523_;
}
v_reusejp_523_:
{
return v___x_524_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter___redArg(lean_object* v_x_551_, lean_object* v_h__1_552_, lean_object* v_h__2_553_){
_start:
{
if (lean_obj_tag(v_x_551_) == 0)
{
lean_object* v_val_554_; lean_object* v___x_555_; 
lean_dec(v_h__2_553_);
v_val_554_ = lean_ctor_get(v_x_551_, 0);
lean_inc(v_val_554_);
lean_dec_ref_known(v_x_551_, 1);
v___x_555_ = lean_apply_1(v_h__1_552_, v_val_554_);
return v___x_555_;
}
else
{
lean_object* v_f_556_; lean_object* v___x_557_; 
lean_dec(v_h__1_552_);
v_f_556_ = lean_ctor_get(v_x_551_, 0);
lean_inc(v_f_556_);
lean_dec_ref_known(v_x_551_, 1);
v___x_557_ = lean_apply_1(v_h__2_553_, v_f_556_);
return v___x_557_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air___private_ZAir_Semantics_0__ZAir_instReprResult_repr_match__1_splitter(lean_object* v_00_u03b1_558_, lean_object* v_motive_559_, lean_object* v_x_560_, lean_object* v_h__1_561_, lean_object* v_h__2_562_){
_start:
{
if (lean_obj_tag(v_x_560_) == 0)
{
lean_object* v_val_563_; lean_object* v___x_564_; 
lean_dec(v_h__2_562_);
v_val_563_ = lean_ctor_get(v_x_560_, 0);
lean_inc(v_val_563_);
lean_dec_ref_known(v_x_560_, 1);
v___x_564_ = lean_apply_1(v_h__1_561_, v_val_563_);
return v___x_564_;
}
else
{
lean_object* v_f_565_; lean_object* v___x_566_; 
lean_dec(v_h__1_561_);
v_f_565_ = lean_ctor_get(v_x_560_, 0);
lean_inc(v_f_565_);
lean_dec_ref_known(v_x_560_, 1);
v___x_566_ = lean_apply_1(v_h__2_562_, v_f_565_);
return v___x_566_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd(lean_object* v_w_569_, lean_object* v_a_570_, lean_object* v_b_571_){
_start:
{
lean_object* v___x_572_; lean_object* v___x_573_; lean_object* v___x_574_; uint8_t v___x_575_; 
v___x_572_ = lean_nat_add(v_a_570_, v_b_571_);
v___x_573_ = lean_unsigned_to_nat(2u);
v___x_574_ = lean_nat_pow(v___x_573_, v_w_569_);
v___x_575_ = lean_nat_dec_lt(v___x_572_, v___x_574_);
lean_dec(v___x_574_);
lean_dec(v___x_572_);
if (v___x_575_ == 0)
{
lean_object* v___x_576_; 
v___x_576_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_576_;
}
else
{
lean_object* v___x_577_; lean_object* v___x_578_; 
v___x_577_ = l_BitVec_add(v_w_569_, v_a_570_, v_b_571_);
v___x_578_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_578_, 0, v___x_577_);
return v___x_578_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uadd___boxed(lean_object* v_w_579_, lean_object* v_a_580_, lean_object* v_b_581_){
_start:
{
lean_object* v_res_582_; 
v_res_582_ = lp_z__air_ZAir_uadd(v_w_579_, v_a_580_, v_b_581_);
lean_dec(v_b_581_);
lean_dec(v_a_580_);
lean_dec(v_w_579_);
return v_res_582_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap(lean_object* v_w_583_, lean_object* v_a_584_, lean_object* v_b_585_){
_start:
{
lean_object* v___x_586_; lean_object* v___x_587_; 
v___x_586_ = l_BitVec_add(v_w_583_, v_a_584_, v_b_585_);
v___x_587_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_587_, 0, v___x_586_);
return v___x_587_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddWrap___boxed(lean_object* v_w_588_, lean_object* v_a_589_, lean_object* v_b_590_){
_start:
{
lean_object* v_res_591_; 
v_res_591_ = lp_z__air_ZAir_uaddWrap(v_w_588_, v_a_589_, v_b_590_);
lean_dec(v_b_590_);
lean_dec(v_a_589_);
lean_dec(v_w_588_);
return v_res_591_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub(lean_object* v_w_592_, lean_object* v_a_593_, lean_object* v_b_594_){
_start:
{
uint8_t v___x_595_; 
v___x_595_ = lean_nat_dec_le(v_b_594_, v_a_593_);
if (v___x_595_ == 0)
{
lean_object* v___x_596_; 
v___x_596_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_596_;
}
else
{
lean_object* v___x_597_; lean_object* v___x_598_; 
v___x_597_ = l_BitVec_sub(v_w_592_, v_a_593_, v_b_594_);
v___x_598_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_598_, 0, v___x_597_);
return v___x_598_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usub___boxed(lean_object* v_w_599_, lean_object* v_a_600_, lean_object* v_b_601_){
_start:
{
lean_object* v_res_602_; 
v_res_602_ = lp_z__air_ZAir_usub(v_w_599_, v_a_600_, v_b_601_);
lean_dec(v_b_601_);
lean_dec(v_a_600_);
lean_dec(v_w_599_);
return v_res_602_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap(lean_object* v_w_603_, lean_object* v_a_604_, lean_object* v_b_605_){
_start:
{
lean_object* v___x_606_; lean_object* v___x_607_; 
v___x_606_ = l_BitVec_sub(v_w_603_, v_a_604_, v_b_605_);
v___x_607_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_607_, 0, v___x_606_);
return v___x_607_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubWrap___boxed(lean_object* v_w_608_, lean_object* v_a_609_, lean_object* v_b_610_){
_start:
{
lean_object* v_res_611_; 
v_res_611_ = lp_z__air_ZAir_usubWrap(v_w_608_, v_a_609_, v_b_610_);
lean_dec(v_b_610_);
lean_dec(v_a_609_);
lean_dec(v_w_608_);
return v_res_611_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul(lean_object* v_w_612_, lean_object* v_a_613_, lean_object* v_b_614_){
_start:
{
lean_object* v___x_615_; lean_object* v___x_616_; lean_object* v___x_617_; uint8_t v___x_618_; 
v___x_615_ = lean_nat_mul(v_a_613_, v_b_614_);
v___x_616_ = lean_unsigned_to_nat(2u);
v___x_617_ = lean_nat_pow(v___x_616_, v_w_612_);
v___x_618_ = lean_nat_dec_lt(v___x_615_, v___x_617_);
lean_dec(v___x_617_);
lean_dec(v___x_615_);
if (v___x_618_ == 0)
{
lean_object* v___x_619_; 
v___x_619_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_619_;
}
else
{
lean_object* v___x_620_; lean_object* v___x_621_; 
v___x_620_ = l_BitVec_mul(v_w_612_, v_a_613_, v_b_614_);
v___x_621_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_621_, 0, v___x_620_);
return v___x_621_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umul___boxed(lean_object* v_w_622_, lean_object* v_a_623_, lean_object* v_b_624_){
_start:
{
lean_object* v_res_625_; 
v_res_625_ = lp_z__air_ZAir_umul(v_w_622_, v_a_623_, v_b_624_);
lean_dec(v_b_624_);
lean_dec(v_a_623_);
lean_dec(v_w_622_);
return v_res_625_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap(lean_object* v_w_626_, lean_object* v_a_627_, lean_object* v_b_628_){
_start:
{
lean_object* v___x_629_; lean_object* v___x_630_; 
v___x_629_ = l_BitVec_mul(v_w_626_, v_a_627_, v_b_628_);
v___x_630_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_630_, 0, v___x_629_);
return v___x_630_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulWrap___boxed(lean_object* v_w_631_, lean_object* v_a_632_, lean_object* v_b_633_){
_start:
{
lean_object* v_res_634_; 
v_res_634_ = lp_z__air_ZAir_umulWrap(v_w_631_, v_a_632_, v_b_633_);
lean_dec(v_b_633_);
lean_dec(v_a_632_);
lean_dec(v_w_631_);
return v_res_634_;
}
}
static lean_object* _init_lp_z__air_ZAir_uaddOverflow___closed__0(void){
_start:
{
lean_object* v___x_635_; lean_object* v___x_636_; 
v___x_635_ = lean_unsigned_to_nat(1u);
v___x_636_ = l_BitVec_ofNat(v___x_635_, v___x_635_);
return v___x_636_;
}
}
static lean_object* _init_lp_z__air_ZAir_uaddOverflow___closed__1(void){
_start:
{
lean_object* v___x_637_; lean_object* v___x_638_; lean_object* v___x_639_; 
v___x_637_ = lean_unsigned_to_nat(0u);
v___x_638_ = lean_unsigned_to_nat(1u);
v___x_639_ = l_BitVec_ofNat(v___x_638_, v___x_637_);
return v___x_639_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow(lean_object* v_w_640_, lean_object* v_a_641_, lean_object* v_b_642_){
_start:
{
lean_object* v___x_643_; lean_object* v___y_645_; lean_object* v___x_648_; lean_object* v___x_649_; lean_object* v___x_650_; uint8_t v___x_651_; 
v___x_643_ = l_BitVec_add(v_w_640_, v_a_641_, v_b_642_);
v___x_648_ = lean_nat_add(v_a_641_, v_b_642_);
v___x_649_ = lean_unsigned_to_nat(2u);
v___x_650_ = lean_nat_pow(v___x_649_, v_w_640_);
v___x_651_ = lean_nat_dec_lt(v___x_648_, v___x_650_);
lean_dec(v___x_650_);
lean_dec(v___x_648_);
if (v___x_651_ == 0)
{
lean_object* v___x_652_; 
v___x_652_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_645_ = v___x_652_;
goto v___jp_644_;
}
else
{
lean_object* v___x_653_; 
v___x_653_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_645_ = v___x_653_;
goto v___jp_644_;
}
v___jp_644_:
{
lean_object* v___x_646_; lean_object* v___x_647_; 
lean_inc(v___y_645_);
v___x_646_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_646_, 0, v___x_643_);
lean_ctor_set(v___x_646_, 1, v___y_645_);
v___x_647_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_647_, 0, v___x_646_);
return v___x_647_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uaddOverflow___boxed(lean_object* v_w_654_, lean_object* v_a_655_, lean_object* v_b_656_){
_start:
{
lean_object* v_res_657_; 
v_res_657_ = lp_z__air_ZAir_uaddOverflow(v_w_654_, v_a_655_, v_b_656_);
lean_dec(v_b_656_);
lean_dec(v_a_655_);
lean_dec(v_w_654_);
return v_res_657_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow(lean_object* v_w_658_, lean_object* v_a_659_, lean_object* v_b_660_){
_start:
{
lean_object* v___x_661_; lean_object* v___y_663_; uint8_t v___x_666_; 
v___x_661_ = l_BitVec_sub(v_w_658_, v_a_659_, v_b_660_);
v___x_666_ = lean_nat_dec_le(v_b_660_, v_a_659_);
if (v___x_666_ == 0)
{
lean_object* v___x_667_; 
v___x_667_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_663_ = v___x_667_;
goto v___jp_662_;
}
else
{
lean_object* v___x_668_; 
v___x_668_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_663_ = v___x_668_;
goto v___jp_662_;
}
v___jp_662_:
{
lean_object* v___x_664_; lean_object* v___x_665_; 
lean_inc(v___y_663_);
v___x_664_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_664_, 0, v___x_661_);
lean_ctor_set(v___x_664_, 1, v___y_663_);
v___x_665_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_665_, 0, v___x_664_);
return v___x_665_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_usubOverflow___boxed(lean_object* v_w_669_, lean_object* v_a_670_, lean_object* v_b_671_){
_start:
{
lean_object* v_res_672_; 
v_res_672_ = lp_z__air_ZAir_usubOverflow(v_w_669_, v_a_670_, v_b_671_);
lean_dec(v_b_671_);
lean_dec(v_a_670_);
lean_dec(v_w_669_);
return v_res_672_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow(lean_object* v_w_673_, lean_object* v_a_674_, lean_object* v_b_675_){
_start:
{
lean_object* v___x_676_; lean_object* v___y_678_; lean_object* v___x_681_; lean_object* v___x_682_; lean_object* v___x_683_; uint8_t v___x_684_; 
v___x_676_ = l_BitVec_mul(v_w_673_, v_a_674_, v_b_675_);
v___x_681_ = lean_nat_mul(v_a_674_, v_b_675_);
v___x_682_ = lean_unsigned_to_nat(2u);
v___x_683_ = lean_nat_pow(v___x_682_, v_w_673_);
v___x_684_ = lean_nat_dec_lt(v___x_681_, v___x_683_);
lean_dec(v___x_683_);
lean_dec(v___x_681_);
if (v___x_684_ == 0)
{
lean_object* v___x_685_; 
v___x_685_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__0, &lp_z__air_ZAir_uaddOverflow___closed__0_once, _init_lp_z__air_ZAir_uaddOverflow___closed__0);
v___y_678_ = v___x_685_;
goto v___jp_677_;
}
else
{
lean_object* v___x_686_; 
v___x_686_ = lean_obj_once(&lp_z__air_ZAir_uaddOverflow___closed__1, &lp_z__air_ZAir_uaddOverflow___closed__1_once, _init_lp_z__air_ZAir_uaddOverflow___closed__1);
v___y_678_ = v___x_686_;
goto v___jp_677_;
}
v___jp_677_:
{
lean_object* v___x_679_; lean_object* v___x_680_; 
lean_inc(v___y_678_);
v___x_679_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_679_, 0, v___x_676_);
lean_ctor_set(v___x_679_, 1, v___y_678_);
v___x_680_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_680_, 0, v___x_679_);
return v___x_680_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_umulOverflow___boxed(lean_object* v_w_687_, lean_object* v_a_688_, lean_object* v_b_689_){
_start:
{
lean_object* v_res_690_; 
v_res_690_ = lp_z__air_ZAir_umulOverflow(v_w_687_, v_a_688_, v_b_689_);
lean_dec(v_b_689_);
lean_dec(v_a_688_);
lean_dec(v_w_687_);
return v_res_690_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd(lean_object* v_w_691_, lean_object* v_a_692_, lean_object* v_b_693_){
_start:
{
lean_object* v___x_696_; lean_object* v___x_697_; lean_object* v_sum_698_; lean_object* v___x_699_; lean_object* v___x_700_; lean_object* v___x_701_; lean_object* v___x_702_; lean_object* v___x_703_; uint8_t v___x_704_; 
lean_inc(v_a_692_);
v___x_696_ = l_BitVec_toInt(v_w_691_, v_a_692_);
lean_inc(v_b_693_);
v___x_697_ = l_BitVec_toInt(v_w_691_, v_b_693_);
v_sum_698_ = lean_int_add(v___x_696_, v___x_697_);
lean_dec(v___x_697_);
lean_dec(v___x_696_);
v___x_699_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___x_700_ = lean_unsigned_to_nat(1u);
v___x_701_ = lean_nat_sub(v_w_691_, v___x_700_);
v___x_702_ = l_Int_pow(v___x_699_, v___x_701_);
lean_dec(v___x_701_);
v___x_703_ = lean_int_neg(v___x_702_);
v___x_704_ = lean_int_dec_le(v___x_703_, v_sum_698_);
lean_dec(v___x_703_);
if (v___x_704_ == 0)
{
lean_dec(v___x_702_);
lean_dec(v_sum_698_);
lean_dec(v_b_693_);
lean_dec(v_a_692_);
goto v___jp_694_;
}
else
{
uint8_t v___x_705_; 
v___x_705_ = lean_int_dec_lt(v_sum_698_, v___x_702_);
lean_dec(v___x_702_);
lean_dec(v_sum_698_);
if (v___x_705_ == 0)
{
lean_dec(v_b_693_);
lean_dec(v_a_692_);
goto v___jp_694_;
}
else
{
lean_object* v___x_706_; lean_object* v___x_707_; 
v___x_706_ = l_BitVec_add(v_w_691_, v_a_692_, v_b_693_);
lean_dec(v_b_693_);
lean_dec(v_a_692_);
v___x_707_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_707_, 0, v___x_706_);
return v___x_707_;
}
}
v___jp_694_:
{
lean_object* v___x_695_; 
v___x_695_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_695_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sadd___boxed(lean_object* v_w_708_, lean_object* v_a_709_, lean_object* v_b_710_){
_start:
{
lean_object* v_res_711_; 
v_res_711_ = lp_z__air_ZAir_sadd(v_w_708_, v_a_709_, v_b_710_);
lean_dec(v_w_708_);
return v_res_711_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub(lean_object* v_w_712_, lean_object* v_a_713_, lean_object* v_b_714_){
_start:
{
lean_object* v___x_717_; lean_object* v___x_718_; lean_object* v_diff_719_; lean_object* v___x_720_; lean_object* v___x_721_; lean_object* v___x_722_; lean_object* v___x_723_; lean_object* v___x_724_; uint8_t v___x_725_; 
lean_inc(v_a_713_);
v___x_717_ = l_BitVec_toInt(v_w_712_, v_a_713_);
lean_inc(v_b_714_);
v___x_718_ = l_BitVec_toInt(v_w_712_, v_b_714_);
v_diff_719_ = lean_int_sub(v___x_717_, v___x_718_);
lean_dec(v___x_718_);
lean_dec(v___x_717_);
v___x_720_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___x_721_ = lean_unsigned_to_nat(1u);
v___x_722_ = lean_nat_sub(v_w_712_, v___x_721_);
v___x_723_ = l_Int_pow(v___x_720_, v___x_722_);
lean_dec(v___x_722_);
v___x_724_ = lean_int_neg(v___x_723_);
v___x_725_ = lean_int_dec_le(v___x_724_, v_diff_719_);
lean_dec(v___x_724_);
if (v___x_725_ == 0)
{
lean_dec(v___x_723_);
lean_dec(v_diff_719_);
lean_dec(v_b_714_);
lean_dec(v_a_713_);
goto v___jp_715_;
}
else
{
uint8_t v___x_726_; 
v___x_726_ = lean_int_dec_lt(v_diff_719_, v___x_723_);
lean_dec(v___x_723_);
lean_dec(v_diff_719_);
if (v___x_726_ == 0)
{
lean_dec(v_b_714_);
lean_dec(v_a_713_);
goto v___jp_715_;
}
else
{
lean_object* v___x_727_; lean_object* v___x_728_; 
v___x_727_ = l_BitVec_sub(v_w_712_, v_a_713_, v_b_714_);
lean_dec(v_b_714_);
lean_dec(v_a_713_);
v___x_728_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_728_, 0, v___x_727_);
return v___x_728_;
}
}
v___jp_715_:
{
lean_object* v___x_716_; 
v___x_716_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_716_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ssub___boxed(lean_object* v_w_729_, lean_object* v_a_730_, lean_object* v_b_731_){
_start:
{
lean_object* v_res_732_; 
v_res_732_ = lp_z__air_ZAir_ssub(v_w_729_, v_a_730_, v_b_731_);
lean_dec(v_w_729_);
return v_res_732_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul(lean_object* v_w_733_, lean_object* v_a_734_, lean_object* v_b_735_){
_start:
{
lean_object* v___x_738_; lean_object* v___x_739_; lean_object* v_prod_740_; lean_object* v___x_741_; lean_object* v___x_742_; lean_object* v___x_743_; lean_object* v___x_744_; lean_object* v___x_745_; uint8_t v___x_746_; 
lean_inc(v_a_734_);
v___x_738_ = l_BitVec_toInt(v_w_733_, v_a_734_);
lean_inc(v_b_735_);
v___x_739_ = l_BitVec_toInt(v_w_733_, v_b_735_);
v_prod_740_ = lean_int_mul(v___x_738_, v___x_739_);
lean_dec(v___x_739_);
lean_dec(v___x_738_);
v___x_741_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___x_742_ = lean_unsigned_to_nat(1u);
v___x_743_ = lean_nat_sub(v_w_733_, v___x_742_);
v___x_744_ = l_Int_pow(v___x_741_, v___x_743_);
lean_dec(v___x_743_);
v___x_745_ = lean_int_neg(v___x_744_);
v___x_746_ = lean_int_dec_le(v___x_745_, v_prod_740_);
lean_dec(v___x_745_);
if (v___x_746_ == 0)
{
lean_dec(v___x_744_);
lean_dec(v_prod_740_);
lean_dec(v_b_735_);
lean_dec(v_a_734_);
goto v___jp_736_;
}
else
{
uint8_t v___x_747_; 
v___x_747_ = lean_int_dec_lt(v_prod_740_, v___x_744_);
lean_dec(v___x_744_);
lean_dec(v_prod_740_);
if (v___x_747_ == 0)
{
lean_dec(v_b_735_);
lean_dec(v_a_734_);
goto v___jp_736_;
}
else
{
lean_object* v___x_748_; lean_object* v___x_749_; 
v___x_748_ = l_BitVec_mul(v_w_733_, v_a_734_, v_b_735_);
lean_dec(v_b_735_);
lean_dec(v_a_734_);
v___x_749_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_749_, 0, v___x_748_);
return v___x_749_;
}
}
v___jp_736_:
{
lean_object* v___x_737_; 
v___x_737_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_737_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_smul___boxed(lean_object* v_w_750_, lean_object* v_a_751_, lean_object* v_b_752_){
_start:
{
lean_object* v_res_753_; 
v_res_753_ = lp_z__air_ZAir_smul(v_w_750_, v_a_751_, v_b_752_);
lean_dec(v_w_750_);
return v_res_753_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg(lean_object* v_a_756_, lean_object* v_b_757_){
_start:
{
lean_object* v___x_758_; uint8_t v___x_759_; 
v___x_758_ = lean_unsigned_to_nat(0u);
v___x_759_ = lean_nat_dec_eq(v_b_757_, v___x_758_);
if (v___x_759_ == 0)
{
lean_object* v___x_760_; lean_object* v___x_761_; 
v___x_760_ = lean_nat_div(v_a_756_, v_b_757_);
v___x_761_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_761_, 0, v___x_760_);
return v___x_761_;
}
else
{
lean_object* v___x_762_; 
v___x_762_ = ((lean_object*)(lp_z__air_ZAir_udiv___redArg___closed__0));
return v___x_762_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___redArg___boxed(lean_object* v_a_763_, lean_object* v_b_764_){
_start:
{
lean_object* v_res_765_; 
v_res_765_ = lp_z__air_ZAir_udiv___redArg(v_a_763_, v_b_764_);
lean_dec(v_b_764_);
lean_dec(v_a_763_);
return v_res_765_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv(lean_object* v_w_766_, lean_object* v_a_767_, lean_object* v_b_768_){
_start:
{
lean_object* v___x_769_; 
v___x_769_ = lp_z__air_ZAir_udiv___redArg(v_a_767_, v_b_768_);
return v___x_769_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_udiv___boxed(lean_object* v_w_770_, lean_object* v_a_771_, lean_object* v_b_772_){
_start:
{
lean_object* v_res_773_; 
v_res_773_ = lp_z__air_ZAir_udiv(v_w_770_, v_a_771_, v_b_772_);
lean_dec(v_b_772_);
lean_dec(v_a_771_);
lean_dec(v_w_770_);
return v_res_773_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg(lean_object* v_a_774_, lean_object* v_b_775_){
_start:
{
lean_object* v___x_776_; uint8_t v___x_777_; 
v___x_776_ = lean_unsigned_to_nat(0u);
v___x_777_ = lean_nat_dec_eq(v_b_775_, v___x_776_);
if (v___x_777_ == 0)
{
lean_object* v___x_778_; lean_object* v___x_779_; 
v___x_778_ = lean_nat_mod(v_a_774_, v_b_775_);
v___x_779_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_779_, 0, v___x_778_);
return v___x_779_;
}
else
{
lean_object* v___x_780_; 
v___x_780_ = ((lean_object*)(lp_z__air_ZAir_udiv___redArg___closed__0));
return v___x_780_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___redArg___boxed(lean_object* v_a_781_, lean_object* v_b_782_){
_start:
{
lean_object* v_res_783_; 
v_res_783_ = lp_z__air_ZAir_urem___redArg(v_a_781_, v_b_782_);
lean_dec(v_b_782_);
lean_dec(v_a_781_);
return v_res_783_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem(lean_object* v_w_784_, lean_object* v_a_785_, lean_object* v_b_786_){
_start:
{
lean_object* v___x_787_; 
v___x_787_ = lp_z__air_ZAir_urem___redArg(v_a_785_, v_b_786_);
return v___x_787_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_urem___boxed(lean_object* v_w_788_, lean_object* v_a_789_, lean_object* v_b_790_){
_start:
{
lean_object* v_res_791_; 
v_res_791_ = lp_z__air_ZAir_urem(v_w_788_, v_a_789_, v_b_790_);
lean_dec(v_b_790_);
lean_dec(v_a_789_);
lean_dec(v_w_788_);
return v_res_791_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg(lean_object* v_a_792_, lean_object* v_b_793_){
_start:
{
lean_object* v___x_794_; lean_object* v___x_795_; 
v___x_794_ = lean_nat_land(v_a_792_, v_b_793_);
v___x_795_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_795_, 0, v___x_794_);
return v___x_795_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___redArg___boxed(lean_object* v_a_796_, lean_object* v_b_797_){
_start:
{
lean_object* v_res_798_; 
v_res_798_ = lp_z__air_ZAir_bitAnd___redArg(v_a_796_, v_b_797_);
lean_dec(v_b_797_);
lean_dec(v_a_796_);
return v_res_798_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd(lean_object* v_w_799_, lean_object* v_a_800_, lean_object* v_b_801_){
_start:
{
lean_object* v___x_802_; 
v___x_802_ = lp_z__air_ZAir_bitAnd___redArg(v_a_800_, v_b_801_);
return v___x_802_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitAnd___boxed(lean_object* v_w_803_, lean_object* v_a_804_, lean_object* v_b_805_){
_start:
{
lean_object* v_res_806_; 
v_res_806_ = lp_z__air_ZAir_bitAnd(v_w_803_, v_a_804_, v_b_805_);
lean_dec(v_b_805_);
lean_dec(v_a_804_);
lean_dec(v_w_803_);
return v_res_806_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg(lean_object* v_a_807_, lean_object* v_b_808_){
_start:
{
lean_object* v___x_809_; lean_object* v___x_810_; 
v___x_809_ = lean_nat_lor(v_a_807_, v_b_808_);
v___x_810_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_810_, 0, v___x_809_);
return v___x_810_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___redArg___boxed(lean_object* v_a_811_, lean_object* v_b_812_){
_start:
{
lean_object* v_res_813_; 
v_res_813_ = lp_z__air_ZAir_bitOr___redArg(v_a_811_, v_b_812_);
lean_dec(v_b_812_);
lean_dec(v_a_811_);
return v_res_813_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr(lean_object* v_w_814_, lean_object* v_a_815_, lean_object* v_b_816_){
_start:
{
lean_object* v___x_817_; 
v___x_817_ = lp_z__air_ZAir_bitOr___redArg(v_a_815_, v_b_816_);
return v___x_817_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitOr___boxed(lean_object* v_w_818_, lean_object* v_a_819_, lean_object* v_b_820_){
_start:
{
lean_object* v_res_821_; 
v_res_821_ = lp_z__air_ZAir_bitOr(v_w_818_, v_a_819_, v_b_820_);
lean_dec(v_b_820_);
lean_dec(v_a_819_);
lean_dec(v_w_818_);
return v_res_821_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg(lean_object* v_a_822_, lean_object* v_b_823_){
_start:
{
lean_object* v___x_824_; lean_object* v___x_825_; 
v___x_824_ = lean_nat_lxor(v_a_822_, v_b_823_);
v___x_825_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_825_, 0, v___x_824_);
return v___x_825_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___redArg___boxed(lean_object* v_a_826_, lean_object* v_b_827_){
_start:
{
lean_object* v_res_828_; 
v_res_828_ = lp_z__air_ZAir_bitXor___redArg(v_a_826_, v_b_827_);
lean_dec(v_b_827_);
lean_dec(v_a_826_);
return v_res_828_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor(lean_object* v_w_829_, lean_object* v_a_830_, lean_object* v_b_831_){
_start:
{
lean_object* v___x_832_; 
v___x_832_ = lp_z__air_ZAir_bitXor___redArg(v_a_830_, v_b_831_);
return v___x_832_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitXor___boxed(lean_object* v_w_833_, lean_object* v_a_834_, lean_object* v_b_835_){
_start:
{
lean_object* v_res_836_; 
v_res_836_ = lp_z__air_ZAir_bitXor(v_w_833_, v_a_834_, v_b_835_);
lean_dec(v_b_835_);
lean_dec(v_a_834_);
lean_dec(v_w_833_);
return v_res_836_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot(lean_object* v_w_837_, lean_object* v_a_838_){
_start:
{
lean_object* v___x_839_; lean_object* v___x_840_; 
v___x_839_ = l_BitVec_not(v_w_837_, v_a_838_);
v___x_840_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_840_, 0, v___x_839_);
return v___x_840_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_bitNot___boxed(lean_object* v_w_841_, lean_object* v_a_842_){
_start:
{
lean_object* v_res_843_; 
v_res_843_ = lp_z__air_ZAir_bitNot(v_w_841_, v_a_842_);
lean_dec(v_a_842_);
lean_dec(v_w_841_);
return v_res_843_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg(lean_object* v_w_844_, lean_object* v_a_845_, lean_object* v_s_846_){
_start:
{
uint8_t v___x_847_; 
v___x_847_ = lean_nat_dec_lt(v_s_846_, v_w_844_);
if (v___x_847_ == 0)
{
lean_object* v___x_848_; 
v___x_848_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_848_;
}
else
{
lean_object* v___x_849_; lean_object* v___x_850_; 
v___x_849_ = l_BitVec_shiftLeft(v_w_844_, v_a_845_, v_s_846_);
v___x_850_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_850_, 0, v___x_849_);
return v___x_850_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___redArg___boxed(lean_object* v_w_851_, lean_object* v_a_852_, lean_object* v_s_853_){
_start:
{
lean_object* v_res_854_; 
v_res_854_ = lp_z__air_ZAir_shl___redArg(v_w_851_, v_a_852_, v_s_853_);
lean_dec(v_s_853_);
lean_dec(v_a_852_);
lean_dec(v_w_851_);
return v_res_854_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl(lean_object* v_w_855_, lean_object* v_k_856_, lean_object* v_a_857_, lean_object* v_s_858_){
_start:
{
lean_object* v___x_859_; 
v___x_859_ = lp_z__air_ZAir_shl___redArg(v_w_855_, v_a_857_, v_s_858_);
return v___x_859_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_shl___boxed(lean_object* v_w_860_, lean_object* v_k_861_, lean_object* v_a_862_, lean_object* v_s_863_){
_start:
{
lean_object* v_res_864_; 
v_res_864_ = lp_z__air_ZAir_shl(v_w_860_, v_k_861_, v_a_862_, v_s_863_);
lean_dec(v_s_863_);
lean_dec(v_a_862_);
lean_dec(v_k_861_);
lean_dec(v_w_860_);
return v_res_864_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg(lean_object* v_w_865_, lean_object* v_a_866_, lean_object* v_s_867_){
_start:
{
uint8_t v___x_868_; 
v___x_868_ = lean_nat_dec_lt(v_s_867_, v_w_865_);
if (v___x_868_ == 0)
{
lean_object* v___x_869_; 
v___x_869_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_869_;
}
else
{
lean_object* v___x_870_; lean_object* v___x_871_; 
v___x_870_ = lean_nat_shiftr(v_a_866_, v_s_867_);
v___x_871_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_871_, 0, v___x_870_);
return v___x_871_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___redArg___boxed(lean_object* v_w_872_, lean_object* v_a_873_, lean_object* v_s_874_){
_start:
{
lean_object* v_res_875_; 
v_res_875_ = lp_z__air_ZAir_ushr___redArg(v_w_872_, v_a_873_, v_s_874_);
lean_dec(v_s_874_);
lean_dec(v_a_873_);
lean_dec(v_w_872_);
return v_res_875_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr(lean_object* v_w_876_, lean_object* v_k_877_, lean_object* v_a_878_, lean_object* v_s_879_){
_start:
{
lean_object* v___x_880_; 
v___x_880_ = lp_z__air_ZAir_ushr___redArg(v_w_876_, v_a_878_, v_s_879_);
return v___x_880_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ushr___boxed(lean_object* v_w_881_, lean_object* v_k_882_, lean_object* v_a_883_, lean_object* v_s_884_){
_start:
{
lean_object* v_res_885_; 
v_res_885_ = lp_z__air_ZAir_ushr(v_w_881_, v_k_882_, v_a_883_, v_s_884_);
lean_dec(v_s_884_);
lean_dec(v_a_883_);
lean_dec(v_k_882_);
lean_dec(v_w_881_);
return v_res_885_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg(lean_object* v_w_886_, lean_object* v_a_887_, lean_object* v_s_888_){
_start:
{
uint8_t v___x_889_; 
v___x_889_ = lean_nat_dec_lt(v_s_888_, v_w_886_);
if (v___x_889_ == 0)
{
lean_object* v___x_890_; 
lean_dec(v_a_887_);
v___x_890_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_890_;
}
else
{
lean_object* v___x_891_; lean_object* v___x_892_; 
v___x_891_ = l_BitVec_sshiftRight(v_w_886_, v_a_887_, v_s_888_);
v___x_892_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_892_, 0, v___x_891_);
return v___x_892_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___redArg___boxed(lean_object* v_w_893_, lean_object* v_a_894_, lean_object* v_s_895_){
_start:
{
lean_object* v_res_896_; 
v_res_896_ = lp_z__air_ZAir_sshr___redArg(v_w_893_, v_a_894_, v_s_895_);
lean_dec(v_s_895_);
lean_dec(v_w_893_);
return v_res_896_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr(lean_object* v_w_897_, lean_object* v_k_898_, lean_object* v_a_899_, lean_object* v_s_900_){
_start:
{
lean_object* v___x_901_; 
v___x_901_ = lp_z__air_ZAir_sshr___redArg(v_w_897_, v_a_899_, v_s_900_);
return v___x_901_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_sshr___boxed(lean_object* v_w_902_, lean_object* v_k_903_, lean_object* v_a_904_, lean_object* v_s_905_){
_start:
{
lean_object* v_res_906_; 
v_res_906_ = lp_z__air_ZAir_sshr(v_w_902_, v_k_903_, v_a_904_, v_s_905_);
lean_dec(v_s_905_);
lean_dec(v_k_903_);
lean_dec(v_w_902_);
return v_res_906_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot(uint8_t v_a_913_){
_start:
{
if (v_a_913_ == 0)
{
lean_object* v___x_914_; 
v___x_914_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__0));
return v___x_914_;
}
else
{
lean_object* v___x_915_; 
v___x_915_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__1));
return v___x_915_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolNot___boxed(lean_object* v_a_916_){
_start:
{
uint8_t v_a_boxed_917_; lean_object* v_res_918_; 
v_a_boxed_917_ = lean_unbox(v_a_916_);
v_res_918_ = lp_z__air_ZAir_boolNot(v_a_boxed_917_);
return v_res_918_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd(uint8_t v_a_919_, uint8_t v_b_920_){
_start:
{
if (v_a_919_ == 0)
{
lean_object* v___x_921_; lean_object* v___x_922_; 
v___x_921_ = lean_box(v_a_919_);
v___x_922_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_922_, 0, v___x_921_);
return v___x_922_;
}
else
{
lean_object* v___x_923_; lean_object* v___x_924_; 
v___x_923_ = lean_box(v_b_920_);
v___x_924_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_924_, 0, v___x_923_);
return v___x_924_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolAnd___boxed(lean_object* v_a_925_, lean_object* v_b_926_){
_start:
{
uint8_t v_a_boxed_927_; uint8_t v_b_boxed_928_; lean_object* v_res_929_; 
v_a_boxed_927_ = lean_unbox(v_a_925_);
v_b_boxed_928_ = lean_unbox(v_b_926_);
v_res_929_ = lp_z__air_ZAir_boolAnd(v_a_boxed_927_, v_b_boxed_928_);
return v_res_929_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr(uint8_t v_a_930_, uint8_t v_b_931_){
_start:
{
if (v_a_930_ == 0)
{
lean_object* v___x_932_; lean_object* v___x_933_; 
v___x_932_ = lean_box(v_b_931_);
v___x_933_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_933_, 0, v___x_932_);
return v___x_933_;
}
else
{
lean_object* v___x_934_; lean_object* v___x_935_; 
v___x_934_ = lean_box(v_a_930_);
v___x_935_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_935_, 0, v___x_934_);
return v___x_935_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolOr___boxed(lean_object* v_a_936_, lean_object* v_b_937_){
_start:
{
uint8_t v_a_boxed_938_; uint8_t v_b_boxed_939_; lean_object* v_res_940_; 
v_a_boxed_938_ = lean_unbox(v_a_936_);
v_b_boxed_939_ = lean_unbox(v_b_937_);
v_res_940_ = lp_z__air_ZAir_boolOr(v_a_boxed_938_, v_b_boxed_939_);
return v_res_940_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq___redArg(lean_object* v_inst_941_, lean_object* v_a_942_, lean_object* v_b_943_){
_start:
{
lean_object* v___x_944_; lean_object* v___x_945_; 
v___x_944_ = lean_apply_2(v_inst_941_, v_a_942_, v_b_943_);
v___x_945_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_945_, 0, v___x_944_);
return v___x_945_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpEq(lean_object* v_00_u03b1_946_, lean_object* v_inst_947_, lean_object* v_a_948_, lean_object* v_b_949_){
_start:
{
lean_object* v___x_950_; 
v___x_950_ = lp_z__air_ZAir_cmpEq___redArg(v_inst_947_, v_a_948_, v_b_949_);
return v___x_950_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq___redArg(lean_object* v_inst_951_, lean_object* v_a_952_, lean_object* v_b_953_){
_start:
{
lean_object* v___x_954_; uint8_t v___x_955_; 
v___x_954_ = lean_apply_2(v_inst_951_, v_a_952_, v_b_953_);
v___x_955_ = lean_unbox(v___x_954_);
if (v___x_955_ == 0)
{
lean_object* v___x_956_; 
v___x_956_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__0));
return v___x_956_;
}
else
{
lean_object* v___x_957_; 
v___x_957_ = ((lean_object*)(lp_z__air_ZAir_boolNot___closed__1));
return v___x_957_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_cmpNeq(lean_object* v_00_u03b1_958_, lean_object* v_inst_959_, lean_object* v_a_960_, lean_object* v_b_961_){
_start:
{
lean_object* v___x_962_; 
v___x_962_ = lp_z__air_ZAir_cmpNeq___redArg(v_inst_959_, v_a_960_, v_b_961_);
return v___x_962_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg(lean_object* v_a_963_, lean_object* v_b_964_){
_start:
{
uint8_t v___x_965_; lean_object* v___x_966_; lean_object* v___x_967_; 
v___x_965_ = lean_nat_dec_lt(v_a_963_, v_b_964_);
v___x_966_ = lean_box(v___x_965_);
v___x_967_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_967_, 0, v___x_966_);
return v___x_967_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___redArg___boxed(lean_object* v_a_968_, lean_object* v_b_969_){
_start:
{
lean_object* v_res_970_; 
v_res_970_ = lp_z__air_ZAir_ucmpLt___redArg(v_a_968_, v_b_969_);
lean_dec(v_b_969_);
lean_dec(v_a_968_);
return v_res_970_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt(lean_object* v_w_971_, lean_object* v_a_972_, lean_object* v_b_973_){
_start:
{
lean_object* v___x_974_; 
v___x_974_ = lp_z__air_ZAir_ucmpLt___redArg(v_a_972_, v_b_973_);
return v___x_974_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLt___boxed(lean_object* v_w_975_, lean_object* v_a_976_, lean_object* v_b_977_){
_start:
{
lean_object* v_res_978_; 
v_res_978_ = lp_z__air_ZAir_ucmpLt(v_w_975_, v_a_976_, v_b_977_);
lean_dec(v_b_977_);
lean_dec(v_a_976_);
lean_dec(v_w_975_);
return v_res_978_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg(lean_object* v_a_979_, lean_object* v_b_980_){
_start:
{
uint8_t v___x_981_; lean_object* v___x_982_; lean_object* v___x_983_; 
v___x_981_ = lean_nat_dec_le(v_a_979_, v_b_980_);
v___x_982_ = lean_box(v___x_981_);
v___x_983_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_983_, 0, v___x_982_);
return v___x_983_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___redArg___boxed(lean_object* v_a_984_, lean_object* v_b_985_){
_start:
{
lean_object* v_res_986_; 
v_res_986_ = lp_z__air_ZAir_ucmpLte___redArg(v_a_984_, v_b_985_);
lean_dec(v_b_985_);
lean_dec(v_a_984_);
return v_res_986_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte(lean_object* v_w_987_, lean_object* v_a_988_, lean_object* v_b_989_){
_start:
{
lean_object* v___x_990_; 
v___x_990_ = lp_z__air_ZAir_ucmpLte___redArg(v_a_988_, v_b_989_);
return v___x_990_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpLte___boxed(lean_object* v_w_991_, lean_object* v_a_992_, lean_object* v_b_993_){
_start:
{
lean_object* v_res_994_; 
v_res_994_ = lp_z__air_ZAir_ucmpLte(v_w_991_, v_a_992_, v_b_993_);
lean_dec(v_b_993_);
lean_dec(v_a_992_);
lean_dec(v_w_991_);
return v_res_994_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg(lean_object* v_a_995_, lean_object* v_b_996_){
_start:
{
uint8_t v___x_997_; lean_object* v___x_998_; lean_object* v___x_999_; 
v___x_997_ = lean_nat_dec_lt(v_b_996_, v_a_995_);
v___x_998_ = lean_box(v___x_997_);
v___x_999_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_999_, 0, v___x_998_);
return v___x_999_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___redArg___boxed(lean_object* v_a_1000_, lean_object* v_b_1001_){
_start:
{
lean_object* v_res_1002_; 
v_res_1002_ = lp_z__air_ZAir_ucmpGt___redArg(v_a_1000_, v_b_1001_);
lean_dec(v_b_1001_);
lean_dec(v_a_1000_);
return v_res_1002_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt(lean_object* v_w_1003_, lean_object* v_a_1004_, lean_object* v_b_1005_){
_start:
{
lean_object* v___x_1006_; 
v___x_1006_ = lp_z__air_ZAir_ucmpGt___redArg(v_a_1004_, v_b_1005_);
return v___x_1006_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGt___boxed(lean_object* v_w_1007_, lean_object* v_a_1008_, lean_object* v_b_1009_){
_start:
{
lean_object* v_res_1010_; 
v_res_1010_ = lp_z__air_ZAir_ucmpGt(v_w_1007_, v_a_1008_, v_b_1009_);
lean_dec(v_b_1009_);
lean_dec(v_a_1008_);
lean_dec(v_w_1007_);
return v_res_1010_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg(lean_object* v_a_1011_, lean_object* v_b_1012_){
_start:
{
uint8_t v___x_1013_; lean_object* v___x_1014_; lean_object* v___x_1015_; 
v___x_1013_ = lean_nat_dec_le(v_b_1012_, v_a_1011_);
v___x_1014_ = lean_box(v___x_1013_);
v___x_1015_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1015_, 0, v___x_1014_);
return v___x_1015_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___redArg___boxed(lean_object* v_a_1016_, lean_object* v_b_1017_){
_start:
{
lean_object* v_res_1018_; 
v_res_1018_ = lp_z__air_ZAir_ucmpGte___redArg(v_a_1016_, v_b_1017_);
lean_dec(v_b_1017_);
lean_dec(v_a_1016_);
return v_res_1018_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte(lean_object* v_w_1019_, lean_object* v_a_1020_, lean_object* v_b_1021_){
_start:
{
lean_object* v___x_1022_; 
v___x_1022_ = lp_z__air_ZAir_ucmpGte___redArg(v_a_1020_, v_b_1021_);
return v___x_1022_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_ucmpGte___boxed(lean_object* v_w_1023_, lean_object* v_a_1024_, lean_object* v_b_1025_){
_start:
{
lean_object* v_res_1026_; 
v_res_1026_ = lp_z__air_ZAir_ucmpGte(v_w_1023_, v_a_1024_, v_b_1025_);
lean_dec(v_b_1025_);
lean_dec(v_a_1024_);
lean_dec(v_w_1023_);
return v_res_1026_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt(lean_object* v_w_1027_, lean_object* v_a_1028_, lean_object* v_b_1029_){
_start:
{
lean_object* v___x_1030_; lean_object* v___x_1031_; uint8_t v___x_1032_; lean_object* v___x_1033_; lean_object* v___x_1034_; 
v___x_1030_ = l_BitVec_toInt(v_w_1027_, v_a_1028_);
v___x_1031_ = l_BitVec_toInt(v_w_1027_, v_b_1029_);
v___x_1032_ = lean_int_dec_lt(v___x_1030_, v___x_1031_);
lean_dec(v___x_1031_);
lean_dec(v___x_1030_);
v___x_1033_ = lean_box(v___x_1032_);
v___x_1034_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1034_, 0, v___x_1033_);
return v___x_1034_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLt___boxed(lean_object* v_w_1035_, lean_object* v_a_1036_, lean_object* v_b_1037_){
_start:
{
lean_object* v_res_1038_; 
v_res_1038_ = lp_z__air_ZAir_scmpLt(v_w_1035_, v_a_1036_, v_b_1037_);
lean_dec(v_w_1035_);
return v_res_1038_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte(lean_object* v_w_1039_, lean_object* v_a_1040_, lean_object* v_b_1041_){
_start:
{
lean_object* v___x_1042_; lean_object* v___x_1043_; uint8_t v___x_1044_; lean_object* v___x_1045_; lean_object* v___x_1046_; 
v___x_1042_ = l_BitVec_toInt(v_w_1039_, v_a_1040_);
v___x_1043_ = l_BitVec_toInt(v_w_1039_, v_b_1041_);
v___x_1044_ = lean_int_dec_le(v___x_1042_, v___x_1043_);
lean_dec(v___x_1043_);
lean_dec(v___x_1042_);
v___x_1045_ = lean_box(v___x_1044_);
v___x_1046_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1046_, 0, v___x_1045_);
return v___x_1046_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpLte___boxed(lean_object* v_w_1047_, lean_object* v_a_1048_, lean_object* v_b_1049_){
_start:
{
lean_object* v_res_1050_; 
v_res_1050_ = lp_z__air_ZAir_scmpLte(v_w_1047_, v_a_1048_, v_b_1049_);
lean_dec(v_w_1047_);
return v_res_1050_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt(lean_object* v_w_1051_, lean_object* v_a_1052_, lean_object* v_b_1053_){
_start:
{
lean_object* v___x_1054_; lean_object* v___x_1055_; uint8_t v___x_1056_; lean_object* v___x_1057_; lean_object* v___x_1058_; 
v___x_1054_ = l_BitVec_toInt(v_w_1051_, v_b_1053_);
v___x_1055_ = l_BitVec_toInt(v_w_1051_, v_a_1052_);
v___x_1056_ = lean_int_dec_lt(v___x_1054_, v___x_1055_);
lean_dec(v___x_1055_);
lean_dec(v___x_1054_);
v___x_1057_ = lean_box(v___x_1056_);
v___x_1058_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1058_, 0, v___x_1057_);
return v___x_1058_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGt___boxed(lean_object* v_w_1059_, lean_object* v_a_1060_, lean_object* v_b_1061_){
_start:
{
lean_object* v_res_1062_; 
v_res_1062_ = lp_z__air_ZAir_scmpGt(v_w_1059_, v_a_1060_, v_b_1061_);
lean_dec(v_w_1059_);
return v_res_1062_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte(lean_object* v_w_1063_, lean_object* v_a_1064_, lean_object* v_b_1065_){
_start:
{
lean_object* v___x_1066_; lean_object* v___x_1067_; uint8_t v___x_1068_; lean_object* v___x_1069_; lean_object* v___x_1070_; 
v___x_1066_ = l_BitVec_toInt(v_w_1063_, v_b_1065_);
v___x_1067_ = l_BitVec_toInt(v_w_1063_, v_a_1064_);
v___x_1068_ = lean_int_dec_le(v___x_1066_, v___x_1067_);
lean_dec(v___x_1067_);
lean_dec(v___x_1066_);
v___x_1069_ = lean_box(v___x_1068_);
v___x_1070_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1070_, 0, v___x_1069_);
return v___x_1070_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_scmpGte___boxed(lean_object* v_w_1071_, lean_object* v_a_1072_, lean_object* v_b_1073_){
_start:
{
lean_object* v_res_1074_; 
v_res_1074_ = lp_z__air_ZAir_scmpGte(v_w_1071_, v_a_1072_, v_b_1073_);
lean_dec(v_w_1071_);
return v_res_1074_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast(lean_object* v_dst_1075_, lean_object* v_src_1076_, lean_object* v_a_1077_){
_start:
{
lean_object* v___x_1078_; lean_object* v___x_1079_; uint8_t v___x_1080_; 
v___x_1078_ = lean_unsigned_to_nat(2u);
v___x_1079_ = lean_nat_pow(v___x_1078_, v_dst_1075_);
v___x_1080_ = lean_nat_dec_lt(v_a_1077_, v___x_1079_);
lean_dec(v___x_1079_);
if (v___x_1080_ == 0)
{
lean_object* v___x_1081_; 
v___x_1081_ = ((lean_object*)(lp_z__air_ZAir_uadd___closed__0));
return v___x_1081_;
}
else
{
lean_object* v___x_1082_; lean_object* v___x_1083_; 
v___x_1082_ = l_BitVec_setWidth(v_src_1076_, v_dst_1075_, v_a_1077_);
v___x_1083_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1083_, 0, v___x_1082_);
return v___x_1083_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_uIntCast___boxed(lean_object* v_dst_1084_, lean_object* v_src_1085_, lean_object* v_a_1086_){
_start:
{
lean_object* v_res_1087_; 
v_res_1087_ = lp_z__air_ZAir_uIntCast(v_dst_1084_, v_src_1085_, v_a_1086_);
lean_dec(v_a_1086_);
lean_dec(v_src_1085_);
lean_dec(v_dst_1084_);
return v_res_1087_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc(lean_object* v_dst_1088_, lean_object* v_src_1089_, lean_object* v_a_1090_){
_start:
{
lean_object* v___x_1091_; lean_object* v___x_1092_; 
v___x_1091_ = l_BitVec_setWidth(v_src_1089_, v_dst_1088_, v_a_1090_);
v___x_1092_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1092_, 0, v___x_1091_);
return v___x_1092_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_trunc___boxed(lean_object* v_dst_1093_, lean_object* v_src_1094_, lean_object* v_a_1095_){
_start:
{
lean_object* v_res_1096_; 
v_res_1096_ = lp_z__air_ZAir_trunc(v_dst_1093_, v_src_1094_, v_a_1095_);
lean_dec(v_a_1095_);
lean_dec(v_src_1094_);
lean_dec(v_dst_1093_);
return v_res_1096_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt(lean_object* v_dst_1097_, uint8_t v_b_1098_){
_start:
{
lean_object* v___y_1100_; 
if (v_b_1098_ == 0)
{
lean_object* v___x_1103_; 
v___x_1103_ = lean_unsigned_to_nat(0u);
v___y_1100_ = v___x_1103_;
goto v___jp_1099_;
}
else
{
lean_object* v___x_1104_; 
v___x_1104_ = lean_unsigned_to_nat(1u);
v___y_1100_ = v___x_1104_;
goto v___jp_1099_;
}
v___jp_1099_:
{
lean_object* v___x_1101_; lean_object* v___x_1102_; 
v___x_1101_ = l_BitVec_ofNat(v_dst_1097_, v___y_1100_);
v___x_1102_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1102_, 0, v___x_1101_);
return v___x_1102_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_boolToInt___boxed(lean_object* v_dst_1105_, lean_object* v_b_1106_){
_start:
{
uint8_t v_b_boxed_1107_; lean_object* v_res_1108_; 
v_b_boxed_1107_ = lean_unbox(v_b_1106_);
v_res_1108_ = lp_z__air_ZAir_boolToInt(v_dst_1105_, v_b_boxed_1107_);
lean_dec(v_dst_1105_);
return v_res_1108_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_lift___redArg(lean_object* v_r_1109_, lean_object* v_m_1110_){
_start:
{
if (lean_obj_tag(v_r_1109_) == 0)
{
lean_object* v_val_1111_; lean_object* v___x_1113_; uint8_t v_isShared_1114_; uint8_t v_isSharedCheck_1119_; 
v_val_1111_ = lean_ctor_get(v_r_1109_, 0);
v_isSharedCheck_1119_ = !lean_is_exclusive(v_r_1109_);
if (v_isSharedCheck_1119_ == 0)
{
v___x_1113_ = v_r_1109_;
v_isShared_1114_ = v_isSharedCheck_1119_;
goto v_resetjp_1112_;
}
else
{
lean_inc(v_val_1111_);
lean_dec(v_r_1109_);
v___x_1113_ = lean_box(0);
v_isShared_1114_ = v_isSharedCheck_1119_;
goto v_resetjp_1112_;
}
v_resetjp_1112_:
{
lean_object* v___x_1115_; lean_object* v___x_1117_; 
v___x_1115_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1115_, 0, v_val_1111_);
lean_ctor_set(v___x_1115_, 1, v_m_1110_);
if (v_isShared_1114_ == 0)
{
lean_ctor_set(v___x_1113_, 0, v___x_1115_);
v___x_1117_ = v___x_1113_;
goto v_reusejp_1116_;
}
else
{
lean_object* v_reuseFailAlloc_1118_; 
v_reuseFailAlloc_1118_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_1118_, 0, v___x_1115_);
v___x_1117_ = v_reuseFailAlloc_1118_;
goto v_reusejp_1116_;
}
v_reusejp_1116_:
{
return v___x_1117_;
}
}
}
else
{
lean_object* v_f_1120_; lean_object* v___x_1122_; uint8_t v_isShared_1123_; uint8_t v_isSharedCheck_1127_; 
lean_dec_ref(v_m_1110_);
v_f_1120_ = lean_ctor_get(v_r_1109_, 0);
v_isSharedCheck_1127_ = !lean_is_exclusive(v_r_1109_);
if (v_isSharedCheck_1127_ == 0)
{
v___x_1122_ = v_r_1109_;
v_isShared_1123_ = v_isSharedCheck_1127_;
goto v_resetjp_1121_;
}
else
{
lean_inc(v_f_1120_);
lean_dec(v_r_1109_);
v___x_1122_ = lean_box(0);
v_isShared_1123_ = v_isSharedCheck_1127_;
goto v_resetjp_1121_;
}
v_resetjp_1121_:
{
lean_object* v___x_1125_; 
if (v_isShared_1123_ == 0)
{
v___x_1125_ = v___x_1122_;
goto v_reusejp_1124_;
}
else
{
lean_object* v_reuseFailAlloc_1126_; 
v_reuseFailAlloc_1126_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v_reuseFailAlloc_1126_, 0, v_f_1120_);
v___x_1125_ = v_reuseFailAlloc_1126_;
goto v_reusejp_1124_;
}
v_reusejp_1124_:
{
return v___x_1125_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_lift(lean_object* v_00_u03b1_1128_, lean_object* v_r_1129_, lean_object* v_m_1130_){
_start:
{
lean_object* v___x_1131_; 
v___x_1131_ = lp_z__air_ZAir_lift___redArg(v_r_1129_, v_m_1130_);
return v___x_1131_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault___redArg(lean_object* v_f_1132_){
_start:
{
lean_object* v___x_1133_; 
v___x_1133_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v___x_1133_, 0, v_f_1132_);
return v___x_1133_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault(lean_object* v_00_u03b1_1134_, lean_object* v_f_1135_, lean_object* v_x_1136_){
_start:
{
lean_object* v___x_1137_; 
v___x_1137_ = lean_alloc_ctor(1, 1, 0);
lean_ctor_set(v___x_1137_, 0, v_f_1135_);
return v___x_1137_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memFault___boxed(lean_object* v_00_u03b1_1138_, lean_object* v_f_1139_, lean_object* v_x_1140_){
_start:
{
lean_object* v_res_1141_; 
v_res_1141_ = lp_z__air_ZAir_memFault(v_00_u03b1_1138_, v_f_1139_, v_x_1140_);
lean_dec_ref(v_x_1140_);
return v_res_1141_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_memAlloc___lam__0(lean_object* v___x_1142_, lean_object* v_nextAlloc_1143_, lean_object* v_size_1144_, lean_object* v_valid_1145_, lean_object* v_a_1146_){
_start:
{
lean_object* v___x_1147_; uint8_t v___x_1148_; 
v___x_1147_ = l_BitVec_sub(v___x_1142_, v_a_1146_, v_nextAlloc_1143_);
v___x_1148_ = lean_nat_dec_lt(v___x_1147_, v_size_1144_);
lean_dec(v___x_1147_);
if (v___x_1148_ == 0)
{
lean_object* v___x_1149_; uint8_t v___x_1150_; 
v___x_1149_ = lean_apply_1(v_valid_1145_, v_a_1146_);
v___x_1150_ = lean_unbox(v___x_1149_);
return v___x_1150_;
}
else
{
lean_dec(v_a_1146_);
lean_dec_ref(v_valid_1145_);
return v___x_1148_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memAlloc___lam__0___boxed(lean_object* v___x_1151_, lean_object* v_nextAlloc_1152_, lean_object* v_size_1153_, lean_object* v_valid_1154_, lean_object* v_a_1155_){
_start:
{
uint8_t v_res_1156_; lean_object* v_r_1157_; 
v_res_1156_ = lp_z__air_ZAir_memAlloc___lam__0(v___x_1151_, v_nextAlloc_1152_, v_size_1153_, v_valid_1154_, v_a_1155_);
lean_dec(v_size_1153_);
lean_dec(v_nextAlloc_1152_);
lean_dec(v___x_1151_);
v_r_1157_ = lean_box(v_res_1156_);
return v_r_1157_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memAlloc(lean_object* v_size_1158_, lean_object* v_m_1159_){
_start:
{
lean_object* v_bytes_1160_; lean_object* v_valid_1161_; lean_object* v_nextAlloc_1162_; lean_object* v___x_1164_; uint8_t v_isShared_1165_; uint8_t v_isSharedCheck_1181_; 
v_bytes_1160_ = lean_ctor_get(v_m_1159_, 0);
v_valid_1161_ = lean_ctor_get(v_m_1159_, 1);
v_nextAlloc_1162_ = lean_ctor_get(v_m_1159_, 2);
v_isSharedCheck_1181_ = !lean_is_exclusive(v_m_1159_);
if (v_isSharedCheck_1181_ == 0)
{
v___x_1164_ = v_m_1159_;
v_isShared_1165_ = v_isSharedCheck_1181_;
goto v_resetjp_1163_;
}
else
{
lean_inc(v_nextAlloc_1162_);
lean_inc(v_valid_1161_);
lean_inc(v_bytes_1160_);
lean_dec(v_m_1159_);
v___x_1164_ = lean_box(0);
v_isShared_1165_ = v_isSharedCheck_1181_;
goto v_resetjp_1163_;
}
v_resetjp_1163_:
{
lean_object* v___x_1166_; lean_object* v_valid_x27_1167_; lean_object* v___x_1168_; lean_object* v___x_1169_; lean_object* v___x_1170_; lean_object* v___x_1171_; lean_object* v___x_1172_; lean_object* v___x_1173_; lean_object* v_stride_1174_; lean_object* v___x_1175_; lean_object* v___x_1177_; 
v___x_1166_ = lean_unsigned_to_nat(64u);
lean_inc(v_size_1158_);
lean_inc(v_nextAlloc_1162_);
v_valid_x27_1167_ = lean_alloc_closure((void*)(lp_z__air_ZAir_memAlloc___lam__0___boxed), 5, 4);
lean_closure_set(v_valid_x27_1167_, 0, v___x_1166_);
lean_closure_set(v_valid_x27_1167_, 1, v_nextAlloc_1162_);
lean_closure_set(v_valid_x27_1167_, 2, v_size_1158_);
lean_closure_set(v_valid_x27_1167_, 3, v_valid_1161_);
v___x_1168_ = lean_unsigned_to_nat(7u);
v___x_1169_ = lean_nat_add(v_size_1158_, v___x_1168_);
lean_dec(v_size_1158_);
v___x_1170_ = lean_unsigned_to_nat(8u);
v___x_1171_ = lean_unsigned_to_nat(3u);
v___x_1172_ = lean_nat_shiftr(v___x_1169_, v___x_1171_);
lean_dec(v___x_1169_);
v___x_1173_ = lean_nat_mul(v___x_1172_, v___x_1170_);
lean_dec(v___x_1172_);
v_stride_1174_ = l_BitVec_ofNat(v___x_1166_, v___x_1173_);
lean_dec(v___x_1173_);
v___x_1175_ = l_BitVec_add(v___x_1166_, v_nextAlloc_1162_, v_stride_1174_);
lean_dec(v_stride_1174_);
if (v_isShared_1165_ == 0)
{
lean_ctor_set(v___x_1164_, 2, v___x_1175_);
lean_ctor_set(v___x_1164_, 1, v_valid_x27_1167_);
v___x_1177_ = v___x_1164_;
goto v_reusejp_1176_;
}
else
{
lean_object* v_reuseFailAlloc_1180_; 
v_reuseFailAlloc_1180_ = lean_alloc_ctor(0, 3, 0);
lean_ctor_set(v_reuseFailAlloc_1180_, 0, v_bytes_1160_);
lean_ctor_set(v_reuseFailAlloc_1180_, 1, v_valid_x27_1167_);
lean_ctor_set(v_reuseFailAlloc_1180_, 2, v___x_1175_);
v___x_1177_ = v_reuseFailAlloc_1180_;
goto v_reusejp_1176_;
}
v_reusejp_1176_:
{
lean_object* v___x_1178_; lean_object* v___x_1179_; 
v___x_1178_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1178_, 0, v_nextAlloc_1162_);
lean_ctor_set(v___x_1178_, 1, v___x_1177_);
v___x_1179_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1179_, 0, v___x_1178_);
return v___x_1179_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrAdd(lean_object* v_w_1182_, lean_object* v_ptr_1183_, lean_object* v_idx_1184_, lean_object* v_elemSize_1185_, lean_object* v_m_1186_){
_start:
{
lean_object* v___x_1187_; lean_object* v___x_1188_; lean_object* v___x_1189_; lean_object* v___x_1190_; lean_object* v___x_1191_; lean_object* v___x_1192_; lean_object* v___x_1193_; 
v___x_1187_ = lean_unsigned_to_nat(64u);
v___x_1188_ = l_BitVec_setWidth(v_w_1182_, v___x_1187_, v_idx_1184_);
v___x_1189_ = l_BitVec_ofNat(v___x_1187_, v_elemSize_1185_);
v___x_1190_ = l_BitVec_mul(v___x_1187_, v___x_1188_, v___x_1189_);
lean_dec(v___x_1189_);
lean_dec(v___x_1188_);
v___x_1191_ = l_BitVec_add(v___x_1187_, v_ptr_1183_, v___x_1190_);
lean_dec(v___x_1190_);
v___x_1192_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1192_, 0, v___x_1191_);
lean_ctor_set(v___x_1192_, 1, v_m_1186_);
v___x_1193_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1193_, 0, v___x_1192_);
return v___x_1193_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrAdd___boxed(lean_object* v_w_1194_, lean_object* v_ptr_1195_, lean_object* v_idx_1196_, lean_object* v_elemSize_1197_, lean_object* v_m_1198_){
_start:
{
lean_object* v_res_1199_; 
v_res_1199_ = lp_z__air_ZAir_memPtrAdd(v_w_1194_, v_ptr_1195_, v_idx_1196_, v_elemSize_1197_, v_m_1198_);
lean_dec(v_elemSize_1197_);
lean_dec(v_idx_1196_);
lean_dec(v_ptr_1195_);
lean_dec(v_w_1194_);
return v_res_1199_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrSub(lean_object* v_w_1200_, lean_object* v_ptr_1201_, lean_object* v_idx_1202_, lean_object* v_elemSize_1203_, lean_object* v_m_1204_){
_start:
{
lean_object* v___x_1205_; lean_object* v___x_1206_; lean_object* v___x_1207_; lean_object* v___x_1208_; lean_object* v___x_1209_; lean_object* v___x_1210_; lean_object* v___x_1211_; 
v___x_1205_ = lean_unsigned_to_nat(64u);
v___x_1206_ = l_BitVec_setWidth(v_w_1200_, v___x_1205_, v_idx_1202_);
v___x_1207_ = l_BitVec_ofNat(v___x_1205_, v_elemSize_1203_);
v___x_1208_ = l_BitVec_mul(v___x_1205_, v___x_1206_, v___x_1207_);
lean_dec(v___x_1207_);
lean_dec(v___x_1206_);
v___x_1209_ = l_BitVec_sub(v___x_1205_, v_ptr_1201_, v___x_1208_);
lean_dec(v___x_1208_);
v___x_1210_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1210_, 0, v___x_1209_);
lean_ctor_set(v___x_1210_, 1, v_m_1204_);
v___x_1211_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1211_, 0, v___x_1210_);
return v___x_1211_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memPtrSub___boxed(lean_object* v_w_1212_, lean_object* v_ptr_1213_, lean_object* v_idx_1214_, lean_object* v_elemSize_1215_, lean_object* v_m_1216_){
_start:
{
lean_object* v_res_1217_; 
v_res_1217_ = lp_z__air_ZAir_memPtrSub(v_w_1212_, v_ptr_1213_, v_idx_1214_, v_elemSize_1215_, v_m_1216_);
lean_dec(v_elemSize_1215_);
lean_dec(v_idx_1214_);
lean_dec(v_ptr_1213_);
lean_dec(v_w_1212_);
return v_res_1217_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU8(lean_object* v_addr_1220_, lean_object* v_m_1221_){
_start:
{
lean_object* v_bytes_1222_; lean_object* v_valid_1223_; lean_object* v___x_1224_; uint8_t v___x_1225_; 
v_bytes_1222_ = lean_ctor_get(v_m_1221_, 0);
v_valid_1223_ = lean_ctor_get(v_m_1221_, 1);
lean_inc_ref(v_valid_1223_);
lean_inc(v_addr_1220_);
v___x_1224_ = lean_apply_1(v_valid_1223_, v_addr_1220_);
v___x_1225_ = lean_unbox(v___x_1224_);
if (v___x_1225_ == 0)
{
lean_object* v___x_1226_; 
lean_dec_ref(v_m_1221_);
lean_dec(v_addr_1220_);
v___x_1226_ = ((lean_object*)(lp_z__air_ZAir_memLoadU8___closed__0));
return v___x_1226_;
}
else
{
lean_object* v___x_1227_; lean_object* v___x_1228_; lean_object* v___x_1229_; 
lean_inc_ref(v_bytes_1222_);
v___x_1227_ = lean_apply_1(v_bytes_1222_, v_addr_1220_);
v___x_1228_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1228_, 0, v___x_1227_);
lean_ctor_set(v___x_1228_, 1, v_m_1221_);
v___x_1229_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1229_, 0, v___x_1228_);
return v___x_1229_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8___lam__0(lean_object* v_addr_1230_, lean_object* v_bytes_1231_, lean_object* v_v_1232_, lean_object* v_a_1233_){
_start:
{
uint8_t v___x_1234_; 
v___x_1234_ = lean_nat_dec_eq(v_a_1233_, v_addr_1230_);
if (v___x_1234_ == 0)
{
lean_object* v___x_1235_; 
v___x_1235_ = lean_apply_1(v_bytes_1231_, v_a_1233_);
return v___x_1235_;
}
else
{
lean_dec(v_a_1233_);
lean_dec_ref(v_bytes_1231_);
lean_inc(v_v_1232_);
return v_v_1232_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8___lam__0___boxed(lean_object* v_addr_1236_, lean_object* v_bytes_1237_, lean_object* v_v_1238_, lean_object* v_a_1239_){
_start:
{
lean_object* v_res_1240_; 
v_res_1240_ = lp_z__air_ZAir_memStoreU8___lam__0(v_addr_1236_, v_bytes_1237_, v_v_1238_, v_a_1239_);
lean_dec(v_v_1238_);
lean_dec(v_addr_1236_);
return v_res_1240_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU8(lean_object* v_addr_1243_, lean_object* v_v_1244_, lean_object* v_m_1245_){
_start:
{
lean_object* v_bytes_1246_; lean_object* v_valid_1247_; lean_object* v_nextAlloc_1248_; lean_object* v___x_1250_; uint8_t v_isShared_1251_; uint8_t v_isSharedCheck_1262_; 
v_bytes_1246_ = lean_ctor_get(v_m_1245_, 0);
v_valid_1247_ = lean_ctor_get(v_m_1245_, 1);
v_nextAlloc_1248_ = lean_ctor_get(v_m_1245_, 2);
v_isSharedCheck_1262_ = !lean_is_exclusive(v_m_1245_);
if (v_isSharedCheck_1262_ == 0)
{
v___x_1250_ = v_m_1245_;
v_isShared_1251_ = v_isSharedCheck_1262_;
goto v_resetjp_1249_;
}
else
{
lean_inc(v_nextAlloc_1248_);
lean_inc(v_valid_1247_);
lean_inc(v_bytes_1246_);
lean_dec(v_m_1245_);
v___x_1250_ = lean_box(0);
v_isShared_1251_ = v_isSharedCheck_1262_;
goto v_resetjp_1249_;
}
v_resetjp_1249_:
{
lean_object* v___x_1252_; uint8_t v___x_1253_; 
lean_inc_ref(v_valid_1247_);
lean_inc(v_addr_1243_);
v___x_1252_ = lean_apply_1(v_valid_1247_, v_addr_1243_);
v___x_1253_ = lean_unbox(v___x_1252_);
if (v___x_1253_ == 0)
{
lean_object* v___x_1254_; 
lean_del_object(v___x_1250_);
lean_dec(v_nextAlloc_1248_);
lean_dec_ref(v_valid_1247_);
lean_dec_ref(v_bytes_1246_);
lean_dec(v_v_1244_);
lean_dec(v_addr_1243_);
v___x_1254_ = ((lean_object*)(lp_z__air_ZAir_memStoreU8___closed__0));
return v___x_1254_;
}
else
{
lean_object* v___f_1255_; lean_object* v___x_1256_; lean_object* v___x_1258_; 
v___f_1255_ = lean_alloc_closure((void*)(lp_z__air_ZAir_memStoreU8___lam__0___boxed), 4, 3);
lean_closure_set(v___f_1255_, 0, v_addr_1243_);
lean_closure_set(v___f_1255_, 1, v_bytes_1246_);
lean_closure_set(v___f_1255_, 2, v_v_1244_);
v___x_1256_ = lean_box(0);
if (v_isShared_1251_ == 0)
{
lean_ctor_set(v___x_1250_, 0, v___f_1255_);
v___x_1258_ = v___x_1250_;
goto v_reusejp_1257_;
}
else
{
lean_object* v_reuseFailAlloc_1261_; 
v_reuseFailAlloc_1261_ = lean_alloc_ctor(0, 3, 0);
lean_ctor_set(v_reuseFailAlloc_1261_, 0, v___f_1255_);
lean_ctor_set(v_reuseFailAlloc_1261_, 1, v_valid_1247_);
lean_ctor_set(v_reuseFailAlloc_1261_, 2, v_nextAlloc_1248_);
v___x_1258_ = v_reuseFailAlloc_1261_;
goto v_reusejp_1257_;
}
v_reusejp_1257_:
{
lean_object* v___x_1259_; lean_object* v___x_1260_; 
v___x_1259_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1259_, 0, v___x_1256_);
lean_ctor_set(v___x_1259_, 1, v___x_1258_);
v___x_1260_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1260_, 0, v___x_1259_);
return v___x_1260_;
}
}
}
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadBool___closed__1(void){
_start:
{
lean_object* v___x_1265_; lean_object* v___x_1266_; lean_object* v___x_1267_; 
v___x_1265_ = lean_unsigned_to_nat(0u);
v___x_1266_ = lean_unsigned_to_nat(8u);
v___x_1267_ = l_BitVec_ofNat(v___x_1266_, v___x_1265_);
return v___x_1267_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadBool(lean_object* v_addr_1268_, lean_object* v_m_1269_){
_start:
{
uint8_t v___y_1271_; lean_object* v_bytes_1275_; lean_object* v_valid_1276_; lean_object* v___x_1277_; uint8_t v___x_1278_; 
v_bytes_1275_ = lean_ctor_get(v_m_1269_, 0);
v_valid_1276_ = lean_ctor_get(v_m_1269_, 1);
lean_inc_ref(v_valid_1276_);
lean_inc(v_addr_1268_);
v___x_1277_ = lean_apply_1(v_valid_1276_, v_addr_1268_);
v___x_1278_ = lean_unbox(v___x_1277_);
if (v___x_1278_ == 0)
{
lean_object* v___x_1279_; 
lean_dec_ref(v_m_1269_);
lean_dec(v_addr_1268_);
v___x_1279_ = ((lean_object*)(lp_z__air_ZAir_memLoadBool___closed__0));
return v___x_1279_;
}
else
{
lean_object* v___x_1280_; lean_object* v___x_1281_; uint8_t v___x_1282_; 
lean_inc_ref(v_bytes_1275_);
v___x_1280_ = lean_apply_1(v_bytes_1275_, v_addr_1268_);
v___x_1281_ = lean_obj_once(&lp_z__air_ZAir_memLoadBool___closed__1, &lp_z__air_ZAir_memLoadBool___closed__1_once, _init_lp_z__air_ZAir_memLoadBool___closed__1);
v___x_1282_ = lean_nat_dec_eq(v___x_1280_, v___x_1281_);
lean_dec(v___x_1280_);
if (v___x_1282_ == 0)
{
uint8_t v___x_1283_; 
v___x_1283_ = lean_unbox(v___x_1277_);
v___y_1271_ = v___x_1283_;
goto v___jp_1270_;
}
else
{
uint8_t v___x_1284_; 
v___x_1284_ = 0;
v___y_1271_ = v___x_1284_;
goto v___jp_1270_;
}
}
v___jp_1270_:
{
lean_object* v___x_1272_; lean_object* v___x_1273_; lean_object* v___x_1274_; 
v___x_1272_ = lean_box(v___y_1271_);
v___x_1273_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1273_, 0, v___x_1272_);
lean_ctor_set(v___x_1273_, 1, v_m_1269_);
v___x_1274_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1274_, 0, v___x_1273_);
return v___x_1274_;
}
}
}
static lean_object* _init_lp_z__air_ZAir_memStoreBool___closed__0(void){
_start:
{
lean_object* v___x_1285_; lean_object* v___x_1286_; lean_object* v___x_1287_; 
v___x_1285_ = lean_unsigned_to_nat(1u);
v___x_1286_ = lean_unsigned_to_nat(8u);
v___x_1287_ = l_BitVec_ofNat(v___x_1286_, v___x_1285_);
return v___x_1287_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreBool(lean_object* v_addr_1288_, uint8_t v_v_1289_, lean_object* v_a_1290_){
_start:
{
if (v_v_1289_ == 0)
{
lean_object* v___x_1291_; lean_object* v___x_1292_; 
v___x_1291_ = lean_obj_once(&lp_z__air_ZAir_memLoadBool___closed__1, &lp_z__air_ZAir_memLoadBool___closed__1_once, _init_lp_z__air_ZAir_memLoadBool___closed__1);
v___x_1292_ = lp_z__air_ZAir_memStoreU8(v_addr_1288_, v___x_1291_, v_a_1290_);
return v___x_1292_;
}
else
{
lean_object* v___x_1293_; lean_object* v___x_1294_; 
v___x_1293_ = lean_obj_once(&lp_z__air_ZAir_memStoreBool___closed__0, &lp_z__air_ZAir_memStoreBool___closed__0_once, _init_lp_z__air_ZAir_memStoreBool___closed__0);
v___x_1294_ = lp_z__air_ZAir_memStoreU8(v_addr_1288_, v___x_1293_, v_a_1290_);
return v___x_1294_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreBool___boxed(lean_object* v_addr_1295_, lean_object* v_v_1296_, lean_object* v_a_1297_){
_start:
{
uint8_t v_v_boxed_1298_; lean_object* v_res_1299_; 
v_v_boxed_1298_ = lean_unbox(v_v_1296_);
v_res_1299_ = lp_z__air_ZAir_memStoreBool(v_addr_1295_, v_v_boxed_1298_, v_a_1297_);
return v_res_1299_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU16___closed__0(void){
_start:
{
lean_object* v___x_1300_; lean_object* v___x_1301_; lean_object* v___x_1302_; 
v___x_1300_ = lean_unsigned_to_nat(1u);
v___x_1301_ = lean_unsigned_to_nat(64u);
v___x_1302_ = l_BitVec_ofNat(v___x_1301_, v___x_1300_);
return v___x_1302_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU16(lean_object* v_addr_1303_, lean_object* v_m_1304_){
_start:
{
lean_object* v_bytes_1307_; lean_object* v_valid_1308_; lean_object* v___x_1309_; uint8_t v___x_1310_; 
v_bytes_1307_ = lean_ctor_get(v_m_1304_, 0);
v_valid_1308_ = lean_ctor_get(v_m_1304_, 1);
lean_inc_ref(v_valid_1308_);
lean_inc(v_addr_1303_);
v___x_1309_ = lean_apply_1(v_valid_1308_, v_addr_1303_);
v___x_1310_ = lean_unbox(v___x_1309_);
if (v___x_1310_ == 0)
{
lean_dec_ref(v_m_1304_);
lean_dec(v_addr_1303_);
goto v___jp_1305_;
}
else
{
lean_object* v___x_1311_; lean_object* v___x_1312_; lean_object* v___x_1313_; lean_object* v___x_1314_; uint8_t v___x_1315_; 
v___x_1311_ = lean_unsigned_to_nat(64u);
v___x_1312_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1313_ = l_BitVec_add(v___x_1311_, v_addr_1303_, v___x_1312_);
lean_inc_ref(v_valid_1308_);
lean_inc(v___x_1313_);
v___x_1314_ = lean_apply_1(v_valid_1308_, v___x_1313_);
v___x_1315_ = lean_unbox(v___x_1314_);
if (v___x_1315_ == 0)
{
lean_dec(v___x_1313_);
lean_dec_ref(v_m_1304_);
lean_dec(v_addr_1303_);
goto v___jp_1305_;
}
else
{
lean_object* v___x_1316_; lean_object* v___x_1317_; lean_object* v___x_1318_; lean_object* v___x_1319_; lean_object* v___x_1320_; lean_object* v___x_1321_; 
v___x_1316_ = lean_unsigned_to_nat(8u);
lean_inc_ref_n(v_bytes_1307_, 2);
v___x_1317_ = lean_apply_1(v_bytes_1307_, v___x_1313_);
v___x_1318_ = lean_apply_1(v_bytes_1307_, v_addr_1303_);
v___x_1319_ = l_BitVec_append___redArg(v___x_1316_, v___x_1317_, v___x_1318_);
lean_dec(v___x_1318_);
lean_dec(v___x_1317_);
v___x_1320_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1320_, 0, v___x_1319_);
lean_ctor_set(v___x_1320_, 1, v_m_1304_);
v___x_1321_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1321_, 0, v___x_1320_);
return v___x_1321_;
}
}
v___jp_1305_:
{
lean_object* v___x_1306_; 
v___x_1306_ = ((lean_object*)(lp_z__air_ZAir_memLoadU8___closed__0));
return v___x_1306_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___lam__0(lean_object* v_addr_1322_, lean_object* v___x_1323_, lean_object* v_bytes_1324_, lean_object* v_b1_1325_, lean_object* v_b0_1326_, lean_object* v_a_1327_){
_start:
{
uint8_t v___x_1328_; 
v___x_1328_ = lean_nat_dec_eq(v_a_1327_, v_addr_1322_);
if (v___x_1328_ == 0)
{
uint8_t v___x_1329_; 
v___x_1329_ = lean_nat_dec_eq(v_a_1327_, v___x_1323_);
if (v___x_1329_ == 0)
{
lean_object* v___x_1330_; 
v___x_1330_ = lean_apply_1(v_bytes_1324_, v_a_1327_);
return v___x_1330_;
}
else
{
lean_dec(v_a_1327_);
lean_dec_ref(v_bytes_1324_);
lean_inc(v_b1_1325_);
return v_b1_1325_;
}
}
else
{
lean_dec(v_a_1327_);
lean_dec_ref(v_bytes_1324_);
lean_inc(v_b0_1326_);
return v_b0_1326_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___lam__0___boxed(lean_object* v_addr_1331_, lean_object* v___x_1332_, lean_object* v_bytes_1333_, lean_object* v_b1_1334_, lean_object* v_b0_1335_, lean_object* v_a_1336_){
_start:
{
lean_object* v_res_1337_; 
v_res_1337_ = lp_z__air_ZAir_memStoreU16___lam__0(v_addr_1331_, v___x_1332_, v_bytes_1333_, v_b1_1334_, v_b0_1335_, v_a_1336_);
lean_dec(v_b0_1335_);
lean_dec(v_b1_1334_);
lean_dec(v___x_1332_);
lean_dec(v_addr_1331_);
return v_res_1337_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16(lean_object* v_addr_1338_, lean_object* v_v_1339_, lean_object* v_m_1340_){
_start:
{
lean_object* v_bytes_1343_; lean_object* v_valid_1344_; lean_object* v_nextAlloc_1345_; lean_object* v___x_1347_; uint8_t v_isShared_1348_; uint8_t v_isSharedCheck_1367_; 
v_bytes_1343_ = lean_ctor_get(v_m_1340_, 0);
v_valid_1344_ = lean_ctor_get(v_m_1340_, 1);
v_nextAlloc_1345_ = lean_ctor_get(v_m_1340_, 2);
v_isSharedCheck_1367_ = !lean_is_exclusive(v_m_1340_);
if (v_isSharedCheck_1367_ == 0)
{
v___x_1347_ = v_m_1340_;
v_isShared_1348_ = v_isSharedCheck_1367_;
goto v_resetjp_1346_;
}
else
{
lean_inc(v_nextAlloc_1345_);
lean_inc(v_valid_1344_);
lean_inc(v_bytes_1343_);
lean_dec(v_m_1340_);
v___x_1347_ = lean_box(0);
v_isShared_1348_ = v_isSharedCheck_1367_;
goto v_resetjp_1346_;
}
v___jp_1341_:
{
lean_object* v___x_1342_; 
v___x_1342_ = ((lean_object*)(lp_z__air_ZAir_memStoreU8___closed__0));
return v___x_1342_;
}
v_resetjp_1346_:
{
lean_object* v___x_1349_; uint8_t v___x_1350_; 
lean_inc_ref(v_valid_1344_);
lean_inc(v_addr_1338_);
v___x_1349_ = lean_apply_1(v_valid_1344_, v_addr_1338_);
v___x_1350_ = lean_unbox(v___x_1349_);
if (v___x_1350_ == 0)
{
lean_del_object(v___x_1347_);
lean_dec(v_nextAlloc_1345_);
lean_dec_ref(v_valid_1344_);
lean_dec_ref(v_bytes_1343_);
lean_dec(v_addr_1338_);
goto v___jp_1341_;
}
else
{
lean_object* v___x_1351_; lean_object* v___x_1352_; lean_object* v___x_1353_; lean_object* v___x_1354_; uint8_t v___x_1355_; 
v___x_1351_ = lean_unsigned_to_nat(64u);
v___x_1352_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1353_ = l_BitVec_add(v___x_1351_, v_addr_1338_, v___x_1352_);
lean_inc_ref(v_valid_1344_);
lean_inc(v___x_1353_);
v___x_1354_ = lean_apply_1(v_valid_1344_, v___x_1353_);
v___x_1355_ = lean_unbox(v___x_1354_);
if (v___x_1355_ == 0)
{
lean_dec(v___x_1353_);
lean_del_object(v___x_1347_);
lean_dec(v_nextAlloc_1345_);
lean_dec_ref(v_valid_1344_);
lean_dec_ref(v_bytes_1343_);
lean_dec(v_addr_1338_);
goto v___jp_1341_;
}
else
{
lean_object* v___x_1356_; lean_object* v___x_1357_; lean_object* v_b0_1358_; lean_object* v_b1_1359_; lean_object* v_bytes_x27_1360_; lean_object* v___x_1361_; lean_object* v___x_1363_; 
v___x_1356_ = lean_unsigned_to_nat(0u);
v___x_1357_ = lean_unsigned_to_nat(8u);
v_b0_1358_ = l_BitVec_extractLsb_x27___redArg(v___x_1356_, v___x_1357_, v_v_1339_);
v_b1_1359_ = l_BitVec_extractLsb_x27___redArg(v___x_1357_, v___x_1357_, v_v_1339_);
v_bytes_x27_1360_ = lean_alloc_closure((void*)(lp_z__air_ZAir_memStoreU16___lam__0___boxed), 6, 5);
lean_closure_set(v_bytes_x27_1360_, 0, v_addr_1338_);
lean_closure_set(v_bytes_x27_1360_, 1, v___x_1353_);
lean_closure_set(v_bytes_x27_1360_, 2, v_bytes_1343_);
lean_closure_set(v_bytes_x27_1360_, 3, v_b1_1359_);
lean_closure_set(v_bytes_x27_1360_, 4, v_b0_1358_);
v___x_1361_ = lean_box(0);
if (v_isShared_1348_ == 0)
{
lean_ctor_set(v___x_1347_, 0, v_bytes_x27_1360_);
v___x_1363_ = v___x_1347_;
goto v_reusejp_1362_;
}
else
{
lean_object* v_reuseFailAlloc_1366_; 
v_reuseFailAlloc_1366_ = lean_alloc_ctor(0, 3, 0);
lean_ctor_set(v_reuseFailAlloc_1366_, 0, v_bytes_x27_1360_);
lean_ctor_set(v_reuseFailAlloc_1366_, 1, v_valid_1344_);
lean_ctor_set(v_reuseFailAlloc_1366_, 2, v_nextAlloc_1345_);
v___x_1363_ = v_reuseFailAlloc_1366_;
goto v_reusejp_1362_;
}
v_reusejp_1362_:
{
lean_object* v___x_1364_; lean_object* v___x_1365_; 
v___x_1364_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1364_, 0, v___x_1361_);
lean_ctor_set(v___x_1364_, 1, v___x_1363_);
v___x_1365_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1365_, 0, v___x_1364_);
return v___x_1365_;
}
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU16___boxed(lean_object* v_addr_1368_, lean_object* v_v_1369_, lean_object* v_m_1370_){
_start:
{
lean_object* v_res_1371_; 
v_res_1371_ = lp_z__air_ZAir_memStoreU16(v_addr_1368_, v_v_1369_, v_m_1370_);
lean_dec(v_v_1369_);
return v_res_1371_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU32___closed__0(void){
_start:
{
lean_object* v___x_1372_; lean_object* v___x_1373_; lean_object* v___x_1374_; 
v___x_1372_ = lean_unsigned_to_nat(2u);
v___x_1373_ = lean_unsigned_to_nat(64u);
v___x_1374_ = l_BitVec_ofNat(v___x_1373_, v___x_1372_);
return v___x_1374_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU32___closed__1(void){
_start:
{
lean_object* v___x_1375_; lean_object* v___x_1376_; lean_object* v___x_1377_; 
v___x_1375_ = lean_unsigned_to_nat(3u);
v___x_1376_ = lean_unsigned_to_nat(64u);
v___x_1377_ = l_BitVec_ofNat(v___x_1376_, v___x_1375_);
return v___x_1377_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU32(lean_object* v_addr_1378_, lean_object* v_m_1379_){
_start:
{
lean_object* v_bytes_1382_; lean_object* v_valid_1383_; lean_object* v___x_1384_; uint8_t v___x_1385_; 
v_bytes_1382_ = lean_ctor_get(v_m_1379_, 0);
v_valid_1383_ = lean_ctor_get(v_m_1379_, 1);
lean_inc_ref(v_valid_1383_);
lean_inc(v_addr_1378_);
v___x_1384_ = lean_apply_1(v_valid_1383_, v_addr_1378_);
v___x_1385_ = lean_unbox(v___x_1384_);
if (v___x_1385_ == 0)
{
lean_dec_ref(v_m_1379_);
lean_dec(v_addr_1378_);
goto v___jp_1380_;
}
else
{
lean_object* v___x_1386_; lean_object* v___x_1387_; lean_object* v___x_1388_; lean_object* v___x_1389_; uint8_t v___x_1390_; 
v___x_1386_ = lean_unsigned_to_nat(64u);
v___x_1387_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1388_ = l_BitVec_add(v___x_1386_, v_addr_1378_, v___x_1387_);
lean_inc_ref(v_valid_1383_);
lean_inc(v___x_1388_);
v___x_1389_ = lean_apply_1(v_valid_1383_, v___x_1388_);
v___x_1390_ = lean_unbox(v___x_1389_);
if (v___x_1390_ == 0)
{
lean_dec(v___x_1388_);
lean_dec_ref(v_m_1379_);
lean_dec(v_addr_1378_);
goto v___jp_1380_;
}
else
{
lean_object* v___x_1391_; lean_object* v___x_1392_; lean_object* v___x_1393_; uint8_t v___x_1394_; 
v___x_1391_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1392_ = l_BitVec_add(v___x_1386_, v_addr_1378_, v___x_1391_);
lean_inc_ref(v_valid_1383_);
lean_inc(v___x_1392_);
v___x_1393_ = lean_apply_1(v_valid_1383_, v___x_1392_);
v___x_1394_ = lean_unbox(v___x_1393_);
if (v___x_1394_ == 0)
{
lean_dec(v___x_1392_);
lean_dec(v___x_1388_);
lean_dec_ref(v_m_1379_);
lean_dec(v_addr_1378_);
goto v___jp_1380_;
}
else
{
lean_object* v___x_1395_; lean_object* v___x_1396_; lean_object* v___x_1397_; uint8_t v___x_1398_; 
v___x_1395_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1396_ = l_BitVec_add(v___x_1386_, v_addr_1378_, v___x_1395_);
lean_inc_ref(v_valid_1383_);
lean_inc(v___x_1396_);
v___x_1397_ = lean_apply_1(v_valid_1383_, v___x_1396_);
v___x_1398_ = lean_unbox(v___x_1397_);
if (v___x_1398_ == 0)
{
lean_dec(v___x_1396_);
lean_dec(v___x_1392_);
lean_dec(v___x_1388_);
lean_dec_ref(v_m_1379_);
lean_dec(v_addr_1378_);
goto v___jp_1380_;
}
else
{
lean_object* v___x_1399_; lean_object* v___x_1400_; lean_object* v___x_1401_; lean_object* v_lo_1402_; lean_object* v___x_1403_; lean_object* v___x_1404_; lean_object* v_hi_1405_; lean_object* v___x_1406_; lean_object* v___x_1407_; lean_object* v___x_1408_; lean_object* v___x_1409_; 
v___x_1399_ = lean_unsigned_to_nat(8u);
lean_inc_ref_n(v_bytes_1382_, 4);
v___x_1400_ = lean_apply_1(v_bytes_1382_, v___x_1388_);
v___x_1401_ = lean_apply_1(v_bytes_1382_, v_addr_1378_);
v_lo_1402_ = l_BitVec_append___redArg(v___x_1399_, v___x_1400_, v___x_1401_);
lean_dec(v___x_1401_);
lean_dec(v___x_1400_);
v___x_1403_ = lean_apply_1(v_bytes_1382_, v___x_1396_);
v___x_1404_ = lean_apply_1(v_bytes_1382_, v___x_1392_);
v_hi_1405_ = l_BitVec_append___redArg(v___x_1399_, v___x_1403_, v___x_1404_);
lean_dec(v___x_1404_);
lean_dec(v___x_1403_);
v___x_1406_ = lean_unsigned_to_nat(16u);
v___x_1407_ = l_BitVec_append___redArg(v___x_1406_, v_hi_1405_, v_lo_1402_);
lean_dec(v_lo_1402_);
lean_dec(v_hi_1405_);
v___x_1408_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1408_, 0, v___x_1407_);
lean_ctor_set(v___x_1408_, 1, v_m_1379_);
v___x_1409_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1409_, 0, v___x_1408_);
return v___x_1409_;
}
}
}
}
v___jp_1380_:
{
lean_object* v___x_1381_; 
v___x_1381_ = ((lean_object*)(lp_z__air_ZAir_memLoadU8___closed__0));
return v___x_1381_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32___lam__0(lean_object* v_addr_1410_, lean_object* v_bytes_1411_, lean_object* v_v_1412_, lean_object* v_a_1413_){
_start:
{
uint8_t v___x_1414_; 
v___x_1414_ = lean_nat_dec_eq(v_a_1413_, v_addr_1410_);
if (v___x_1414_ == 0)
{
lean_object* v___x_1415_; lean_object* v___x_1416_; lean_object* v___x_1417_; uint8_t v___x_1418_; 
v___x_1415_ = lean_unsigned_to_nat(64u);
v___x_1416_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1417_ = l_BitVec_add(v___x_1415_, v_addr_1410_, v___x_1416_);
v___x_1418_ = lean_nat_dec_eq(v_a_1413_, v___x_1417_);
lean_dec(v___x_1417_);
if (v___x_1418_ == 0)
{
lean_object* v___x_1419_; lean_object* v___x_1420_; uint8_t v___x_1421_; 
v___x_1419_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1420_ = l_BitVec_add(v___x_1415_, v_addr_1410_, v___x_1419_);
v___x_1421_ = lean_nat_dec_eq(v_a_1413_, v___x_1420_);
lean_dec(v___x_1420_);
if (v___x_1421_ == 0)
{
lean_object* v___x_1422_; lean_object* v___x_1423_; uint8_t v___x_1424_; 
v___x_1422_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1423_ = l_BitVec_add(v___x_1415_, v_addr_1410_, v___x_1422_);
v___x_1424_ = lean_nat_dec_eq(v_a_1413_, v___x_1423_);
lean_dec(v___x_1423_);
if (v___x_1424_ == 0)
{
lean_object* v___x_1425_; 
v___x_1425_ = lean_apply_1(v_bytes_1411_, v_a_1413_);
return v___x_1425_;
}
else
{
lean_object* v___x_1426_; lean_object* v___x_1427_; lean_object* v___x_1428_; 
lean_dec(v_a_1413_);
lean_dec_ref(v_bytes_1411_);
v___x_1426_ = lean_unsigned_to_nat(24u);
v___x_1427_ = lean_unsigned_to_nat(8u);
v___x_1428_ = l_BitVec_extractLsb_x27___redArg(v___x_1426_, v___x_1427_, v_v_1412_);
return v___x_1428_;
}
}
else
{
lean_object* v___x_1429_; lean_object* v___x_1430_; lean_object* v___x_1431_; 
lean_dec(v_a_1413_);
lean_dec_ref(v_bytes_1411_);
v___x_1429_ = lean_unsigned_to_nat(16u);
v___x_1430_ = lean_unsigned_to_nat(8u);
v___x_1431_ = l_BitVec_extractLsb_x27___redArg(v___x_1429_, v___x_1430_, v_v_1412_);
return v___x_1431_;
}
}
else
{
lean_object* v___x_1432_; lean_object* v___x_1433_; 
lean_dec(v_a_1413_);
lean_dec_ref(v_bytes_1411_);
v___x_1432_ = lean_unsigned_to_nat(8u);
v___x_1433_ = l_BitVec_extractLsb_x27___redArg(v___x_1432_, v___x_1432_, v_v_1412_);
return v___x_1433_;
}
}
else
{
lean_object* v___x_1434_; lean_object* v___x_1435_; lean_object* v___x_1436_; 
lean_dec(v_a_1413_);
lean_dec_ref(v_bytes_1411_);
v___x_1434_ = lean_unsigned_to_nat(0u);
v___x_1435_ = lean_unsigned_to_nat(8u);
v___x_1436_ = l_BitVec_extractLsb_x27___redArg(v___x_1434_, v___x_1435_, v_v_1412_);
return v___x_1436_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32___lam__0___boxed(lean_object* v_addr_1437_, lean_object* v_bytes_1438_, lean_object* v_v_1439_, lean_object* v_a_1440_){
_start:
{
lean_object* v_res_1441_; 
v_res_1441_ = lp_z__air_ZAir_memStoreU32___lam__0(v_addr_1437_, v_bytes_1438_, v_v_1439_, v_a_1440_);
lean_dec(v_v_1439_);
lean_dec(v_addr_1437_);
return v_res_1441_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU32(lean_object* v_addr_1442_, lean_object* v_v_1443_, lean_object* v_m_1444_){
_start:
{
lean_object* v_bytes_1447_; lean_object* v_valid_1448_; lean_object* v_nextAlloc_1449_; lean_object* v___x_1451_; uint8_t v_isShared_1452_; uint8_t v_isSharedCheck_1475_; 
v_bytes_1447_ = lean_ctor_get(v_m_1444_, 0);
v_valid_1448_ = lean_ctor_get(v_m_1444_, 1);
v_nextAlloc_1449_ = lean_ctor_get(v_m_1444_, 2);
v_isSharedCheck_1475_ = !lean_is_exclusive(v_m_1444_);
if (v_isSharedCheck_1475_ == 0)
{
v___x_1451_ = v_m_1444_;
v_isShared_1452_ = v_isSharedCheck_1475_;
goto v_resetjp_1450_;
}
else
{
lean_inc(v_nextAlloc_1449_);
lean_inc(v_valid_1448_);
lean_inc(v_bytes_1447_);
lean_dec(v_m_1444_);
v___x_1451_ = lean_box(0);
v_isShared_1452_ = v_isSharedCheck_1475_;
goto v_resetjp_1450_;
}
v___jp_1445_:
{
lean_object* v___x_1446_; 
v___x_1446_ = ((lean_object*)(lp_z__air_ZAir_memStoreU8___closed__0));
return v___x_1446_;
}
v_resetjp_1450_:
{
lean_object* v___x_1453_; uint8_t v___x_1454_; 
lean_inc_ref(v_valid_1448_);
lean_inc(v_addr_1442_);
v___x_1453_ = lean_apply_1(v_valid_1448_, v_addr_1442_);
v___x_1454_ = lean_unbox(v___x_1453_);
if (v___x_1454_ == 0)
{
lean_del_object(v___x_1451_);
lean_dec(v_nextAlloc_1449_);
lean_dec_ref(v_valid_1448_);
lean_dec_ref(v_bytes_1447_);
lean_dec(v_v_1443_);
lean_dec(v_addr_1442_);
goto v___jp_1445_;
}
else
{
lean_object* v___x_1455_; lean_object* v___x_1456_; lean_object* v___x_1457_; lean_object* v___x_1458_; uint8_t v___x_1459_; 
v___x_1455_ = lean_unsigned_to_nat(64u);
v___x_1456_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1457_ = l_BitVec_add(v___x_1455_, v_addr_1442_, v___x_1456_);
lean_inc_ref(v_valid_1448_);
v___x_1458_ = lean_apply_1(v_valid_1448_, v___x_1457_);
v___x_1459_ = lean_unbox(v___x_1458_);
if (v___x_1459_ == 0)
{
lean_del_object(v___x_1451_);
lean_dec(v_nextAlloc_1449_);
lean_dec_ref(v_valid_1448_);
lean_dec_ref(v_bytes_1447_);
lean_dec(v_v_1443_);
lean_dec(v_addr_1442_);
goto v___jp_1445_;
}
else
{
lean_object* v___x_1460_; lean_object* v___x_1461_; lean_object* v___x_1462_; uint8_t v___x_1463_; 
v___x_1460_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1461_ = l_BitVec_add(v___x_1455_, v_addr_1442_, v___x_1460_);
lean_inc_ref(v_valid_1448_);
v___x_1462_ = lean_apply_1(v_valid_1448_, v___x_1461_);
v___x_1463_ = lean_unbox(v___x_1462_);
if (v___x_1463_ == 0)
{
lean_del_object(v___x_1451_);
lean_dec(v_nextAlloc_1449_);
lean_dec_ref(v_valid_1448_);
lean_dec_ref(v_bytes_1447_);
lean_dec(v_v_1443_);
lean_dec(v_addr_1442_);
goto v___jp_1445_;
}
else
{
lean_object* v___x_1464_; lean_object* v___x_1465_; lean_object* v___x_1466_; uint8_t v___x_1467_; 
v___x_1464_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1465_ = l_BitVec_add(v___x_1455_, v_addr_1442_, v___x_1464_);
lean_inc_ref(v_valid_1448_);
v___x_1466_ = lean_apply_1(v_valid_1448_, v___x_1465_);
v___x_1467_ = lean_unbox(v___x_1466_);
if (v___x_1467_ == 0)
{
lean_del_object(v___x_1451_);
lean_dec(v_nextAlloc_1449_);
lean_dec_ref(v_valid_1448_);
lean_dec_ref(v_bytes_1447_);
lean_dec(v_v_1443_);
lean_dec(v_addr_1442_);
goto v___jp_1445_;
}
else
{
lean_object* v_bytes_x27_1468_; lean_object* v___x_1469_; lean_object* v___x_1471_; 
v_bytes_x27_1468_ = lean_alloc_closure((void*)(lp_z__air_ZAir_memStoreU32___lam__0___boxed), 4, 3);
lean_closure_set(v_bytes_x27_1468_, 0, v_addr_1442_);
lean_closure_set(v_bytes_x27_1468_, 1, v_bytes_1447_);
lean_closure_set(v_bytes_x27_1468_, 2, v_v_1443_);
v___x_1469_ = lean_box(0);
if (v_isShared_1452_ == 0)
{
lean_ctor_set(v___x_1451_, 0, v_bytes_x27_1468_);
v___x_1471_ = v___x_1451_;
goto v_reusejp_1470_;
}
else
{
lean_object* v_reuseFailAlloc_1474_; 
v_reuseFailAlloc_1474_ = lean_alloc_ctor(0, 3, 0);
lean_ctor_set(v_reuseFailAlloc_1474_, 0, v_bytes_x27_1468_);
lean_ctor_set(v_reuseFailAlloc_1474_, 1, v_valid_1448_);
lean_ctor_set(v_reuseFailAlloc_1474_, 2, v_nextAlloc_1449_);
v___x_1471_ = v_reuseFailAlloc_1474_;
goto v_reusejp_1470_;
}
v_reusejp_1470_:
{
lean_object* v___x_1472_; lean_object* v___x_1473_; 
v___x_1472_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1472_, 0, v___x_1469_);
lean_ctor_set(v___x_1472_, 1, v___x_1471_);
v___x_1473_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1473_, 0, v___x_1472_);
return v___x_1473_;
}
}
}
}
}
}
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU64___closed__0(void){
_start:
{
lean_object* v___x_1476_; lean_object* v___x_1477_; lean_object* v___x_1478_; 
v___x_1476_ = lean_unsigned_to_nat(4u);
v___x_1477_ = lean_unsigned_to_nat(64u);
v___x_1478_ = l_BitVec_ofNat(v___x_1477_, v___x_1476_);
return v___x_1478_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU64___closed__1(void){
_start:
{
lean_object* v___x_1479_; lean_object* v___x_1480_; lean_object* v___x_1481_; 
v___x_1479_ = lean_unsigned_to_nat(5u);
v___x_1480_ = lean_unsigned_to_nat(64u);
v___x_1481_ = l_BitVec_ofNat(v___x_1480_, v___x_1479_);
return v___x_1481_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU64___closed__2(void){
_start:
{
lean_object* v___x_1482_; lean_object* v___x_1483_; lean_object* v___x_1484_; 
v___x_1482_ = lean_unsigned_to_nat(6u);
v___x_1483_ = lean_unsigned_to_nat(64u);
v___x_1484_ = l_BitVec_ofNat(v___x_1483_, v___x_1482_);
return v___x_1484_;
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadU64___closed__3(void){
_start:
{
lean_object* v___x_1485_; lean_object* v___x_1486_; lean_object* v___x_1487_; 
v___x_1485_ = lean_unsigned_to_nat(7u);
v___x_1486_ = lean_unsigned_to_nat(64u);
v___x_1487_ = l_BitVec_ofNat(v___x_1486_, v___x_1485_);
return v___x_1487_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadU64(lean_object* v_addr_1488_, lean_object* v_m_1489_){
_start:
{
lean_object* v_bytes_1492_; lean_object* v_valid_1493_; lean_object* v___x_1494_; uint8_t v___x_1495_; 
v_bytes_1492_ = lean_ctor_get(v_m_1489_, 0);
v_valid_1493_ = lean_ctor_get(v_m_1489_, 1);
lean_inc_ref(v_valid_1493_);
lean_inc(v_addr_1488_);
v___x_1494_ = lean_apply_1(v_valid_1493_, v_addr_1488_);
v___x_1495_ = lean_unbox(v___x_1494_);
if (v___x_1495_ == 0)
{
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1496_; lean_object* v___x_1497_; lean_object* v___x_1498_; lean_object* v___x_1499_; uint8_t v___x_1500_; 
v___x_1496_ = lean_unsigned_to_nat(64u);
v___x_1497_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1498_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1497_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1498_);
v___x_1499_ = lean_apply_1(v_valid_1493_, v___x_1498_);
v___x_1500_ = lean_unbox(v___x_1499_);
if (v___x_1500_ == 0)
{
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1501_; lean_object* v___x_1502_; lean_object* v___x_1503_; uint8_t v___x_1504_; 
v___x_1501_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1502_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1501_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1502_);
v___x_1503_ = lean_apply_1(v_valid_1493_, v___x_1502_);
v___x_1504_ = lean_unbox(v___x_1503_);
if (v___x_1504_ == 0)
{
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1505_; lean_object* v___x_1506_; lean_object* v___x_1507_; uint8_t v___x_1508_; 
v___x_1505_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1506_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1505_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1506_);
v___x_1507_ = lean_apply_1(v_valid_1493_, v___x_1506_);
v___x_1508_ = lean_unbox(v___x_1507_);
if (v___x_1508_ == 0)
{
lean_dec(v___x_1506_);
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1509_; lean_object* v___x_1510_; lean_object* v___x_1511_; uint8_t v___x_1512_; 
v___x_1509_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__0, &lp_z__air_ZAir_memLoadU64___closed__0_once, _init_lp_z__air_ZAir_memLoadU64___closed__0);
v___x_1510_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1509_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1510_);
v___x_1511_ = lean_apply_1(v_valid_1493_, v___x_1510_);
v___x_1512_ = lean_unbox(v___x_1511_);
if (v___x_1512_ == 0)
{
lean_dec(v___x_1510_);
lean_dec(v___x_1506_);
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1513_; lean_object* v___x_1514_; lean_object* v___x_1515_; uint8_t v___x_1516_; 
v___x_1513_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__1, &lp_z__air_ZAir_memLoadU64___closed__1_once, _init_lp_z__air_ZAir_memLoadU64___closed__1);
v___x_1514_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1513_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1514_);
v___x_1515_ = lean_apply_1(v_valid_1493_, v___x_1514_);
v___x_1516_ = lean_unbox(v___x_1515_);
if (v___x_1516_ == 0)
{
lean_dec(v___x_1514_);
lean_dec(v___x_1510_);
lean_dec(v___x_1506_);
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1517_; lean_object* v___x_1518_; lean_object* v___x_1519_; uint8_t v___x_1520_; 
v___x_1517_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__2, &lp_z__air_ZAir_memLoadU64___closed__2_once, _init_lp_z__air_ZAir_memLoadU64___closed__2);
v___x_1518_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1517_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1518_);
v___x_1519_ = lean_apply_1(v_valid_1493_, v___x_1518_);
v___x_1520_ = lean_unbox(v___x_1519_);
if (v___x_1520_ == 0)
{
lean_dec(v___x_1518_);
lean_dec(v___x_1514_);
lean_dec(v___x_1510_);
lean_dec(v___x_1506_);
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1521_; lean_object* v___x_1522_; lean_object* v___x_1523_; uint8_t v___x_1524_; 
v___x_1521_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__3, &lp_z__air_ZAir_memLoadU64___closed__3_once, _init_lp_z__air_ZAir_memLoadU64___closed__3);
v___x_1522_ = l_BitVec_add(v___x_1496_, v_addr_1488_, v___x_1521_);
lean_inc_ref(v_valid_1493_);
lean_inc(v___x_1522_);
v___x_1523_ = lean_apply_1(v_valid_1493_, v___x_1522_);
v___x_1524_ = lean_unbox(v___x_1523_);
if (v___x_1524_ == 0)
{
lean_dec(v___x_1522_);
lean_dec(v___x_1518_);
lean_dec(v___x_1514_);
lean_dec(v___x_1510_);
lean_dec(v___x_1506_);
lean_dec(v___x_1502_);
lean_dec(v___x_1498_);
lean_dec_ref(v_m_1489_);
lean_dec(v_addr_1488_);
goto v___jp_1490_;
}
else
{
lean_object* v___x_1525_; lean_object* v___x_1526_; lean_object* v___x_1527_; lean_object* v_w0_1528_; lean_object* v___x_1529_; lean_object* v___x_1530_; lean_object* v_w1_1531_; lean_object* v___x_1532_; lean_object* v___x_1533_; lean_object* v_w2_1534_; lean_object* v___x_1535_; lean_object* v___x_1536_; lean_object* v_w3_1537_; lean_object* v___x_1538_; lean_object* v___x_1539_; lean_object* v___x_1540_; lean_object* v___x_1541_; lean_object* v___x_1542_; lean_object* v___x_1543_; lean_object* v___x_1544_; 
v___x_1525_ = lean_unsigned_to_nat(8u);
lean_inc_ref_n(v_bytes_1492_, 8);
v___x_1526_ = lean_apply_1(v_bytes_1492_, v___x_1498_);
v___x_1527_ = lean_apply_1(v_bytes_1492_, v_addr_1488_);
v_w0_1528_ = l_BitVec_append___redArg(v___x_1525_, v___x_1526_, v___x_1527_);
lean_dec(v___x_1527_);
lean_dec(v___x_1526_);
v___x_1529_ = lean_apply_1(v_bytes_1492_, v___x_1506_);
v___x_1530_ = lean_apply_1(v_bytes_1492_, v___x_1502_);
v_w1_1531_ = l_BitVec_append___redArg(v___x_1525_, v___x_1529_, v___x_1530_);
lean_dec(v___x_1530_);
lean_dec(v___x_1529_);
v___x_1532_ = lean_apply_1(v_bytes_1492_, v___x_1514_);
v___x_1533_ = lean_apply_1(v_bytes_1492_, v___x_1510_);
v_w2_1534_ = l_BitVec_append___redArg(v___x_1525_, v___x_1532_, v___x_1533_);
lean_dec(v___x_1533_);
lean_dec(v___x_1532_);
v___x_1535_ = lean_apply_1(v_bytes_1492_, v___x_1522_);
v___x_1536_ = lean_apply_1(v_bytes_1492_, v___x_1518_);
v_w3_1537_ = l_BitVec_append___redArg(v___x_1525_, v___x_1535_, v___x_1536_);
lean_dec(v___x_1536_);
lean_dec(v___x_1535_);
v___x_1538_ = lean_unsigned_to_nat(16u);
v___x_1539_ = lean_unsigned_to_nat(32u);
v___x_1540_ = l_BitVec_append___redArg(v___x_1538_, v_w3_1537_, v_w2_1534_);
lean_dec(v_w2_1534_);
lean_dec(v_w3_1537_);
v___x_1541_ = l_BitVec_append___redArg(v___x_1538_, v_w1_1531_, v_w0_1528_);
lean_dec(v_w0_1528_);
lean_dec(v_w1_1531_);
v___x_1542_ = l_BitVec_append___redArg(v___x_1539_, v___x_1540_, v___x_1541_);
lean_dec(v___x_1541_);
lean_dec(v___x_1540_);
v___x_1543_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1543_, 0, v___x_1542_);
lean_ctor_set(v___x_1543_, 1, v_m_1489_);
v___x_1544_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1544_, 0, v___x_1543_);
return v___x_1544_;
}
}
}
}
}
}
}
}
v___jp_1490_:
{
lean_object* v___x_1491_; 
v___x_1491_ = ((lean_object*)(lp_z__air_ZAir_memLoadU8___closed__0));
return v___x_1491_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64___lam__0(lean_object* v_addr_1545_, lean_object* v_bytes_1546_, lean_object* v_v_1547_, lean_object* v_a_1548_){
_start:
{
uint8_t v___x_1549_; 
v___x_1549_ = lean_nat_dec_eq(v_a_1548_, v_addr_1545_);
if (v___x_1549_ == 0)
{
lean_object* v___x_1550_; lean_object* v___x_1551_; lean_object* v___x_1552_; uint8_t v___x_1553_; 
v___x_1550_ = lean_unsigned_to_nat(64u);
v___x_1551_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1552_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1551_);
v___x_1553_ = lean_nat_dec_eq(v_a_1548_, v___x_1552_);
lean_dec(v___x_1552_);
if (v___x_1553_ == 0)
{
lean_object* v___x_1554_; lean_object* v___x_1555_; uint8_t v___x_1556_; 
v___x_1554_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1555_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1554_);
v___x_1556_ = lean_nat_dec_eq(v_a_1548_, v___x_1555_);
lean_dec(v___x_1555_);
if (v___x_1556_ == 0)
{
lean_object* v___x_1557_; lean_object* v___x_1558_; uint8_t v___x_1559_; 
v___x_1557_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1558_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1557_);
v___x_1559_ = lean_nat_dec_eq(v_a_1548_, v___x_1558_);
lean_dec(v___x_1558_);
if (v___x_1559_ == 0)
{
lean_object* v___x_1560_; lean_object* v___x_1561_; uint8_t v___x_1562_; 
v___x_1560_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__0, &lp_z__air_ZAir_memLoadU64___closed__0_once, _init_lp_z__air_ZAir_memLoadU64___closed__0);
v___x_1561_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1560_);
v___x_1562_ = lean_nat_dec_eq(v_a_1548_, v___x_1561_);
lean_dec(v___x_1561_);
if (v___x_1562_ == 0)
{
lean_object* v___x_1563_; lean_object* v___x_1564_; uint8_t v___x_1565_; 
v___x_1563_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__1, &lp_z__air_ZAir_memLoadU64___closed__1_once, _init_lp_z__air_ZAir_memLoadU64___closed__1);
v___x_1564_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1563_);
v___x_1565_ = lean_nat_dec_eq(v_a_1548_, v___x_1564_);
lean_dec(v___x_1564_);
if (v___x_1565_ == 0)
{
lean_object* v___x_1566_; lean_object* v___x_1567_; uint8_t v___x_1568_; 
v___x_1566_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__2, &lp_z__air_ZAir_memLoadU64___closed__2_once, _init_lp_z__air_ZAir_memLoadU64___closed__2);
v___x_1567_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1566_);
v___x_1568_ = lean_nat_dec_eq(v_a_1548_, v___x_1567_);
lean_dec(v___x_1567_);
if (v___x_1568_ == 0)
{
lean_object* v___x_1569_; lean_object* v___x_1570_; uint8_t v___x_1571_; 
v___x_1569_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__3, &lp_z__air_ZAir_memLoadU64___closed__3_once, _init_lp_z__air_ZAir_memLoadU64___closed__3);
v___x_1570_ = l_BitVec_add(v___x_1550_, v_addr_1545_, v___x_1569_);
v___x_1571_ = lean_nat_dec_eq(v_a_1548_, v___x_1570_);
lean_dec(v___x_1570_);
if (v___x_1571_ == 0)
{
lean_object* v___x_1572_; 
v___x_1572_ = lean_apply_1(v_bytes_1546_, v_a_1548_);
return v___x_1572_;
}
else
{
lean_object* v___x_1573_; lean_object* v___x_1574_; lean_object* v___x_1575_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1573_ = lean_unsigned_to_nat(56u);
v___x_1574_ = lean_unsigned_to_nat(8u);
v___x_1575_ = l_BitVec_extractLsb_x27___redArg(v___x_1573_, v___x_1574_, v_v_1547_);
return v___x_1575_;
}
}
else
{
lean_object* v___x_1576_; lean_object* v___x_1577_; lean_object* v___x_1578_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1576_ = lean_unsigned_to_nat(48u);
v___x_1577_ = lean_unsigned_to_nat(8u);
v___x_1578_ = l_BitVec_extractLsb_x27___redArg(v___x_1576_, v___x_1577_, v_v_1547_);
return v___x_1578_;
}
}
else
{
lean_object* v___x_1579_; lean_object* v___x_1580_; lean_object* v___x_1581_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1579_ = lean_unsigned_to_nat(40u);
v___x_1580_ = lean_unsigned_to_nat(8u);
v___x_1581_ = l_BitVec_extractLsb_x27___redArg(v___x_1579_, v___x_1580_, v_v_1547_);
return v___x_1581_;
}
}
else
{
lean_object* v___x_1582_; lean_object* v___x_1583_; lean_object* v___x_1584_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1582_ = lean_unsigned_to_nat(32u);
v___x_1583_ = lean_unsigned_to_nat(8u);
v___x_1584_ = l_BitVec_extractLsb_x27___redArg(v___x_1582_, v___x_1583_, v_v_1547_);
return v___x_1584_;
}
}
else
{
lean_object* v___x_1585_; lean_object* v___x_1586_; lean_object* v___x_1587_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1585_ = lean_unsigned_to_nat(24u);
v___x_1586_ = lean_unsigned_to_nat(8u);
v___x_1587_ = l_BitVec_extractLsb_x27___redArg(v___x_1585_, v___x_1586_, v_v_1547_);
return v___x_1587_;
}
}
else
{
lean_object* v___x_1588_; lean_object* v___x_1589_; lean_object* v___x_1590_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1588_ = lean_unsigned_to_nat(16u);
v___x_1589_ = lean_unsigned_to_nat(8u);
v___x_1590_ = l_BitVec_extractLsb_x27___redArg(v___x_1588_, v___x_1589_, v_v_1547_);
return v___x_1590_;
}
}
else
{
lean_object* v___x_1591_; lean_object* v___x_1592_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1591_ = lean_unsigned_to_nat(8u);
v___x_1592_ = l_BitVec_extractLsb_x27___redArg(v___x_1591_, v___x_1591_, v_v_1547_);
return v___x_1592_;
}
}
else
{
lean_object* v___x_1593_; lean_object* v___x_1594_; lean_object* v___x_1595_; 
lean_dec(v_a_1548_);
lean_dec_ref(v_bytes_1546_);
v___x_1593_ = lean_unsigned_to_nat(0u);
v___x_1594_ = lean_unsigned_to_nat(8u);
v___x_1595_ = l_BitVec_extractLsb_x27___redArg(v___x_1593_, v___x_1594_, v_v_1547_);
return v___x_1595_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64___lam__0___boxed(lean_object* v_addr_1596_, lean_object* v_bytes_1597_, lean_object* v_v_1598_, lean_object* v_a_1599_){
_start:
{
lean_object* v_res_1600_; 
v_res_1600_ = lp_z__air_ZAir_memStoreU64___lam__0(v_addr_1596_, v_bytes_1597_, v_v_1598_, v_a_1599_);
lean_dec(v_v_1598_);
lean_dec(v_addr_1596_);
return v_res_1600_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreU64(lean_object* v_addr_1601_, lean_object* v_v_1602_, lean_object* v_m_1603_){
_start:
{
lean_object* v_bytes_1606_; lean_object* v_valid_1607_; lean_object* v_nextAlloc_1608_; lean_object* v___x_1610_; uint8_t v_isShared_1611_; uint8_t v_isSharedCheck_1650_; 
v_bytes_1606_ = lean_ctor_get(v_m_1603_, 0);
v_valid_1607_ = lean_ctor_get(v_m_1603_, 1);
v_nextAlloc_1608_ = lean_ctor_get(v_m_1603_, 2);
v_isSharedCheck_1650_ = !lean_is_exclusive(v_m_1603_);
if (v_isSharedCheck_1650_ == 0)
{
v___x_1610_ = v_m_1603_;
v_isShared_1611_ = v_isSharedCheck_1650_;
goto v_resetjp_1609_;
}
else
{
lean_inc(v_nextAlloc_1608_);
lean_inc(v_valid_1607_);
lean_inc(v_bytes_1606_);
lean_dec(v_m_1603_);
v___x_1610_ = lean_box(0);
v_isShared_1611_ = v_isSharedCheck_1650_;
goto v_resetjp_1609_;
}
v___jp_1604_:
{
lean_object* v___x_1605_; 
v___x_1605_ = ((lean_object*)(lp_z__air_ZAir_memStoreU8___closed__0));
return v___x_1605_;
}
v_resetjp_1609_:
{
lean_object* v___x_1612_; uint8_t v___x_1613_; 
lean_inc_ref(v_valid_1607_);
lean_inc(v_addr_1601_);
v___x_1612_ = lean_apply_1(v_valid_1607_, v_addr_1601_);
v___x_1613_ = lean_unbox(v___x_1612_);
if (v___x_1613_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1614_; lean_object* v___x_1615_; lean_object* v___x_1616_; lean_object* v___x_1617_; uint8_t v___x_1618_; 
v___x_1614_ = lean_unsigned_to_nat(64u);
v___x_1615_ = lean_obj_once(&lp_z__air_ZAir_memLoadU16___closed__0, &lp_z__air_ZAir_memLoadU16___closed__0_once, _init_lp_z__air_ZAir_memLoadU16___closed__0);
v___x_1616_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1615_);
lean_inc_ref(v_valid_1607_);
v___x_1617_ = lean_apply_1(v_valid_1607_, v___x_1616_);
v___x_1618_ = lean_unbox(v___x_1617_);
if (v___x_1618_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1619_; lean_object* v___x_1620_; lean_object* v___x_1621_; uint8_t v___x_1622_; 
v___x_1619_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__0, &lp_z__air_ZAir_memLoadU32___closed__0_once, _init_lp_z__air_ZAir_memLoadU32___closed__0);
v___x_1620_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1619_);
lean_inc_ref(v_valid_1607_);
v___x_1621_ = lean_apply_1(v_valid_1607_, v___x_1620_);
v___x_1622_ = lean_unbox(v___x_1621_);
if (v___x_1622_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1623_; lean_object* v___x_1624_; lean_object* v___x_1625_; uint8_t v___x_1626_; 
v___x_1623_ = lean_obj_once(&lp_z__air_ZAir_memLoadU32___closed__1, &lp_z__air_ZAir_memLoadU32___closed__1_once, _init_lp_z__air_ZAir_memLoadU32___closed__1);
v___x_1624_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1623_);
lean_inc_ref(v_valid_1607_);
v___x_1625_ = lean_apply_1(v_valid_1607_, v___x_1624_);
v___x_1626_ = lean_unbox(v___x_1625_);
if (v___x_1626_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1627_; lean_object* v___x_1628_; lean_object* v___x_1629_; uint8_t v___x_1630_; 
v___x_1627_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__0, &lp_z__air_ZAir_memLoadU64___closed__0_once, _init_lp_z__air_ZAir_memLoadU64___closed__0);
v___x_1628_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1627_);
lean_inc_ref(v_valid_1607_);
v___x_1629_ = lean_apply_1(v_valid_1607_, v___x_1628_);
v___x_1630_ = lean_unbox(v___x_1629_);
if (v___x_1630_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1631_; lean_object* v___x_1632_; lean_object* v___x_1633_; uint8_t v___x_1634_; 
v___x_1631_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__1, &lp_z__air_ZAir_memLoadU64___closed__1_once, _init_lp_z__air_ZAir_memLoadU64___closed__1);
v___x_1632_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1631_);
lean_inc_ref(v_valid_1607_);
v___x_1633_ = lean_apply_1(v_valid_1607_, v___x_1632_);
v___x_1634_ = lean_unbox(v___x_1633_);
if (v___x_1634_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1635_; lean_object* v___x_1636_; lean_object* v___x_1637_; uint8_t v___x_1638_; 
v___x_1635_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__2, &lp_z__air_ZAir_memLoadU64___closed__2_once, _init_lp_z__air_ZAir_memLoadU64___closed__2);
v___x_1636_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1635_);
lean_inc_ref(v_valid_1607_);
v___x_1637_ = lean_apply_1(v_valid_1607_, v___x_1636_);
v___x_1638_ = lean_unbox(v___x_1637_);
if (v___x_1638_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v___x_1639_; lean_object* v___x_1640_; lean_object* v___x_1641_; uint8_t v___x_1642_; 
v___x_1639_ = lean_obj_once(&lp_z__air_ZAir_memLoadU64___closed__3, &lp_z__air_ZAir_memLoadU64___closed__3_once, _init_lp_z__air_ZAir_memLoadU64___closed__3);
v___x_1640_ = l_BitVec_add(v___x_1614_, v_addr_1601_, v___x_1639_);
lean_inc_ref(v_valid_1607_);
v___x_1641_ = lean_apply_1(v_valid_1607_, v___x_1640_);
v___x_1642_ = lean_unbox(v___x_1641_);
if (v___x_1642_ == 0)
{
lean_del_object(v___x_1610_);
lean_dec(v_nextAlloc_1608_);
lean_dec_ref(v_valid_1607_);
lean_dec_ref(v_bytes_1606_);
lean_dec(v_v_1602_);
lean_dec(v_addr_1601_);
goto v___jp_1604_;
}
else
{
lean_object* v_bytes_x27_1643_; lean_object* v___x_1644_; lean_object* v___x_1646_; 
v_bytes_x27_1643_ = lean_alloc_closure((void*)(lp_z__air_ZAir_memStoreU64___lam__0___boxed), 4, 3);
lean_closure_set(v_bytes_x27_1643_, 0, v_addr_1601_);
lean_closure_set(v_bytes_x27_1643_, 1, v_bytes_1606_);
lean_closure_set(v_bytes_x27_1643_, 2, v_v_1602_);
v___x_1644_ = lean_box(0);
if (v_isShared_1611_ == 0)
{
lean_ctor_set(v___x_1610_, 0, v_bytes_x27_1643_);
v___x_1646_ = v___x_1610_;
goto v_reusejp_1645_;
}
else
{
lean_object* v_reuseFailAlloc_1649_; 
v_reuseFailAlloc_1649_ = lean_alloc_ctor(0, 3, 0);
lean_ctor_set(v_reuseFailAlloc_1649_, 0, v_bytes_x27_1643_);
lean_ctor_set(v_reuseFailAlloc_1649_, 1, v_valid_1607_);
lean_ctor_set(v_reuseFailAlloc_1649_, 2, v_nextAlloc_1608_);
v___x_1646_ = v_reuseFailAlloc_1649_;
goto v_reusejp_1645_;
}
v_reusejp_1645_:
{
lean_object* v___x_1647_; lean_object* v___x_1648_; 
v___x_1647_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v___x_1647_, 0, v___x_1644_);
lean_ctor_set(v___x_1647_, 1, v___x_1646_);
v___x_1648_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v___x_1648_, 0, v___x_1647_);
return v___x_1648_;
}
}
}
}
}
}
}
}
}
}
}
}
static lean_object* _init_lp_z__air_ZAir_memLoadSlice___closed__0(void){
_start:
{
lean_object* v___x_1651_; lean_object* v___x_1652_; lean_object* v___x_1653_; 
v___x_1651_ = lean_unsigned_to_nat(8u);
v___x_1652_ = lean_unsigned_to_nat(64u);
v___x_1653_ = l_BitVec_ofNat(v___x_1652_, v___x_1651_);
return v___x_1653_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memLoadSlice(lean_object* v_addr_1656_, lean_object* v_a_1657_){
_start:
{
lean_object* v___x_1658_; 
lean_inc(v_addr_1656_);
v___x_1658_ = lp_z__air_ZAir_memLoadU64(v_addr_1656_, v_a_1657_);
if (lean_obj_tag(v___x_1658_) == 0)
{
lean_object* v_val_1659_; lean_object* v_fst_1660_; lean_object* v_snd_1661_; lean_object* v___x_1663_; uint8_t v_isShared_1664_; uint8_t v_isSharedCheck_1690_; 
v_val_1659_ = lean_ctor_get(v___x_1658_, 0);
lean_inc(v_val_1659_);
lean_dec_ref_known(v___x_1658_, 1);
v_fst_1660_ = lean_ctor_get(v_val_1659_, 0);
v_snd_1661_ = lean_ctor_get(v_val_1659_, 1);
v_isSharedCheck_1690_ = !lean_is_exclusive(v_val_1659_);
if (v_isSharedCheck_1690_ == 0)
{
v___x_1663_ = v_val_1659_;
v_isShared_1664_ = v_isSharedCheck_1690_;
goto v_resetjp_1662_;
}
else
{
lean_inc(v_snd_1661_);
lean_inc(v_fst_1660_);
lean_dec(v_val_1659_);
v___x_1663_ = lean_box(0);
v_isShared_1664_ = v_isSharedCheck_1690_;
goto v_resetjp_1662_;
}
v_resetjp_1662_:
{
lean_object* v___x_1665_; lean_object* v___x_1666_; lean_object* v___x_1667_; lean_object* v___x_1668_; 
v___x_1665_ = lean_unsigned_to_nat(64u);
v___x_1666_ = lean_obj_once(&lp_z__air_ZAir_memLoadSlice___closed__0, &lp_z__air_ZAir_memLoadSlice___closed__0_once, _init_lp_z__air_ZAir_memLoadSlice___closed__0);
v___x_1667_ = l_BitVec_add(v___x_1665_, v_addr_1656_, v___x_1666_);
lean_dec(v_addr_1656_);
v___x_1668_ = lp_z__air_ZAir_memLoadU64(v___x_1667_, v_snd_1661_);
if (lean_obj_tag(v___x_1668_) == 0)
{
lean_object* v_val_1669_; lean_object* v___x_1671_; uint8_t v_isShared_1672_; uint8_t v_isSharedCheck_1688_; 
v_val_1669_ = lean_ctor_get(v___x_1668_, 0);
v_isSharedCheck_1688_ = !lean_is_exclusive(v___x_1668_);
if (v_isSharedCheck_1688_ == 0)
{
v___x_1671_ = v___x_1668_;
v_isShared_1672_ = v_isSharedCheck_1688_;
goto v_resetjp_1670_;
}
else
{
lean_inc(v_val_1669_);
lean_dec(v___x_1668_);
v___x_1671_ = lean_box(0);
v_isShared_1672_ = v_isSharedCheck_1688_;
goto v_resetjp_1670_;
}
v_resetjp_1670_:
{
lean_object* v_fst_1673_; lean_object* v_snd_1674_; lean_object* v___x_1676_; uint8_t v_isShared_1677_; uint8_t v_isSharedCheck_1687_; 
v_fst_1673_ = lean_ctor_get(v_val_1669_, 0);
v_snd_1674_ = lean_ctor_get(v_val_1669_, 1);
v_isSharedCheck_1687_ = !lean_is_exclusive(v_val_1669_);
if (v_isSharedCheck_1687_ == 0)
{
v___x_1676_ = v_val_1669_;
v_isShared_1677_ = v_isSharedCheck_1687_;
goto v_resetjp_1675_;
}
else
{
lean_inc(v_snd_1674_);
lean_inc(v_fst_1673_);
lean_dec(v_val_1669_);
v___x_1676_ = lean_box(0);
v_isShared_1677_ = v_isSharedCheck_1687_;
goto v_resetjp_1675_;
}
v_resetjp_1675_:
{
lean_object* v___x_1679_; 
if (v_isShared_1677_ == 0)
{
lean_ctor_set(v___x_1676_, 1, v_fst_1673_);
lean_ctor_set(v___x_1676_, 0, v_fst_1660_);
v___x_1679_ = v___x_1676_;
goto v_reusejp_1678_;
}
else
{
lean_object* v_reuseFailAlloc_1686_; 
v_reuseFailAlloc_1686_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v_reuseFailAlloc_1686_, 0, v_fst_1660_);
lean_ctor_set(v_reuseFailAlloc_1686_, 1, v_fst_1673_);
v___x_1679_ = v_reuseFailAlloc_1686_;
goto v_reusejp_1678_;
}
v_reusejp_1678_:
{
lean_object* v___x_1681_; 
if (v_isShared_1664_ == 0)
{
lean_ctor_set(v___x_1663_, 1, v_snd_1674_);
lean_ctor_set(v___x_1663_, 0, v___x_1679_);
v___x_1681_ = v___x_1663_;
goto v_reusejp_1680_;
}
else
{
lean_object* v_reuseFailAlloc_1685_; 
v_reuseFailAlloc_1685_ = lean_alloc_ctor(0, 2, 0);
lean_ctor_set(v_reuseFailAlloc_1685_, 0, v___x_1679_);
lean_ctor_set(v_reuseFailAlloc_1685_, 1, v_snd_1674_);
v___x_1681_ = v_reuseFailAlloc_1685_;
goto v_reusejp_1680_;
}
v_reusejp_1680_:
{
lean_object* v___x_1683_; 
if (v_isShared_1672_ == 0)
{
lean_ctor_set(v___x_1671_, 0, v___x_1681_);
v___x_1683_ = v___x_1671_;
goto v_reusejp_1682_;
}
else
{
lean_object* v_reuseFailAlloc_1684_; 
v_reuseFailAlloc_1684_ = lean_alloc_ctor(0, 1, 0);
lean_ctor_set(v_reuseFailAlloc_1684_, 0, v___x_1681_);
v___x_1683_ = v_reuseFailAlloc_1684_;
goto v_reusejp_1682_;
}
v_reusejp_1682_:
{
return v___x_1683_;
}
}
}
}
}
}
else
{
lean_object* v___x_1689_; 
lean_dec_ref_known(v___x_1668_, 1);
lean_del_object(v___x_1663_);
lean_dec(v_fst_1660_);
v___x_1689_ = ((lean_object*)(lp_z__air_ZAir_memLoadSlice___closed__1));
return v___x_1689_;
}
}
}
else
{
lean_object* v___x_1691_; 
lean_dec_ref_known(v___x_1658_, 1);
lean_dec(v_addr_1656_);
v___x_1691_ = ((lean_object*)(lp_z__air_ZAir_memLoadSlice___closed__1));
return v___x_1691_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_memStoreSlice(lean_object* v_addr_1692_, lean_object* v_s_1693_, lean_object* v_a_1694_){
_start:
{
lean_object* v_fst_1695_; lean_object* v_snd_1696_; lean_object* v___x_1697_; 
v_fst_1695_ = lean_ctor_get(v_s_1693_, 0);
lean_inc(v_fst_1695_);
v_snd_1696_ = lean_ctor_get(v_s_1693_, 1);
lean_inc(v_snd_1696_);
lean_dec_ref(v_s_1693_);
lean_inc(v_addr_1692_);
v___x_1697_ = lp_z__air_ZAir_memStoreU64(v_addr_1692_, v_fst_1695_, v_a_1694_);
if (lean_obj_tag(v___x_1697_) == 0)
{
lean_object* v_val_1698_; lean_object* v_snd_1699_; lean_object* v___x_1700_; lean_object* v___x_1701_; lean_object* v___x_1702_; lean_object* v___x_1703_; 
v_val_1698_ = lean_ctor_get(v___x_1697_, 0);
lean_inc(v_val_1698_);
lean_dec_ref_known(v___x_1697_, 1);
v_snd_1699_ = lean_ctor_get(v_val_1698_, 1);
lean_inc(v_snd_1699_);
lean_dec(v_val_1698_);
v___x_1700_ = lean_unsigned_to_nat(64u);
v___x_1701_ = lean_obj_once(&lp_z__air_ZAir_memLoadSlice___closed__0, &lp_z__air_ZAir_memLoadSlice___closed__0_once, _init_lp_z__air_ZAir_memLoadSlice___closed__0);
v___x_1702_ = l_BitVec_add(v___x_1700_, v_addr_1692_, v___x_1701_);
lean_dec(v_addr_1692_);
v___x_1703_ = lp_z__air_ZAir_memStoreU64(v___x_1702_, v_snd_1696_, v_snd_1699_);
return v___x_1703_;
}
else
{
lean_dec(v_snd_1696_);
lean_dec(v_addr_1692_);
return v___x_1697_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___redArg(lean_object* v_x_1704_){
_start:
{
lean_object* v___x_1705_; 
v___x_1705_ = lean_obj_tag_nat(v_x_1704_);
return v___x_1705_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___redArg___boxed(lean_object* v_x_1706_){
_start:
{
lean_object* v_res_1707_; 
v_res_1707_ = lp_z__air_ZAir_LoopStep_ctorIdx___impl___redArg(v_x_1706_);
lean_dec(v_x_1706_);
return v_res_1707_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl(lean_object* v_00_u03b2_1708_, lean_object* v_00_u03c1_1709_, lean_object* v_x_1710_){
_start:
{
lean_object* v___x_1711_; 
v___x_1711_ = lean_obj_tag_nat(v_x_1710_);
return v___x_1711_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorIdx___impl___boxed(lean_object* v_00_u03b2_1712_, lean_object* v_00_u03c1_1713_, lean_object* v_x_1714_){
_start:
{
lean_object* v_res_1715_; 
v_res_1715_ = lp_z__air_ZAir_LoopStep_ctorIdx___impl(v_00_u03b2_1712_, v_00_u03c1_1713_, v_x_1714_);
lean_dec(v_x_1714_);
return v_res_1715_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim___redArg(lean_object* v_t_1716_, lean_object* v_k_1717_){
_start:
{
if (lean_obj_tag(v_t_1716_) == 0)
{
return v_k_1717_;
}
else
{
lean_object* v_val_1718_; lean_object* v___x_1719_; 
v_val_1718_ = lean_ctor_get(v_t_1716_, 0);
lean_inc(v_val_1718_);
lean_dec(v_t_1716_);
v___x_1719_ = lean_apply_1(v_k_1717_, v_val_1718_);
return v___x_1719_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim(lean_object* v_00_u03b2_1720_, lean_object* v_00_u03c1_1721_, lean_object* v_motive_1722_, lean_object* v_ctorIdx_1723_, lean_object* v_t_1724_, lean_object* v_h_1725_, lean_object* v_k_1726_){
_start:
{
lean_object* v___x_1727_; 
v___x_1727_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1724_, v_k_1726_);
return v___x_1727_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ctorElim___boxed(lean_object* v_00_u03b2_1728_, lean_object* v_00_u03c1_1729_, lean_object* v_motive_1730_, lean_object* v_ctorIdx_1731_, lean_object* v_t_1732_, lean_object* v_h_1733_, lean_object* v_k_1734_){
_start:
{
lean_object* v_res_1735_; 
v_res_1735_ = lp_z__air_ZAir_LoopStep_ctorElim(v_00_u03b2_1728_, v_00_u03c1_1729_, v_motive_1730_, v_ctorIdx_1731_, v_t_1732_, v_h_1733_, v_k_1734_);
lean_dec(v_ctorIdx_1731_);
return v_res_1735_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_repeat_elim___redArg(lean_object* v_t_1736_, lean_object* v_repeat_1737_){
_start:
{
lean_object* v___x_1738_; 
v___x_1738_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1736_, v_repeat_1737_);
return v___x_1738_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_repeat_elim(lean_object* v_00_u03b2_1739_, lean_object* v_00_u03c1_1740_, lean_object* v_motive_1741_, lean_object* v_t_1742_, lean_object* v_h_1743_, lean_object* v_repeat_1744_){
_start:
{
lean_object* v___x_1745_; 
v___x_1745_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1742_, v_repeat_1744_);
return v___x_1745_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_break_elim___redArg(lean_object* v_t_1746_, lean_object* v_break_1747_){
_start:
{
lean_object* v___x_1748_; 
v___x_1748_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1746_, v_break_1747_);
return v___x_1748_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_break_elim(lean_object* v_00_u03b2_1749_, lean_object* v_00_u03c1_1750_, lean_object* v_motive_1751_, lean_object* v_t_1752_, lean_object* v_h_1753_, lean_object* v_break_1754_){
_start:
{
lean_object* v___x_1755_; 
v___x_1755_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1752_, v_break_1754_);
return v___x_1755_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ret_elim___redArg(lean_object* v_t_1756_, lean_object* v_ret_1757_){
_start:
{
lean_object* v___x_1758_; 
v___x_1758_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1756_, v_ret_1757_);
return v___x_1758_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_LoopStep_ret_elim(lean_object* v_00_u03b2_1759_, lean_object* v_00_u03c1_1760_, lean_object* v_motive_1761_, lean_object* v_t_1762_, lean_object* v_h_1763_, lean_object* v_ret_1764_){
_start:
{
lean_object* v___x_1765_; 
v___x_1765_ = lp_z__air_ZAir_LoopStep_ctorElim___redArg(v_t_1762_, v_ret_1764_);
return v___x_1765_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg(lean_object* v_inst_1781_, lean_object* v_inst_1782_, lean_object* v_x_1783_, lean_object* v_prec_1784_){
_start:
{
lean_object* v___y_1786_; 
switch(lean_obj_tag(v_x_1783_))
{
case 0:
{
lean_object* v___x_1792_; uint8_t v___x_1793_; 
lean_dec_ref(v_inst_1782_);
lean_dec_ref(v_inst_1781_);
v___x_1792_ = lean_unsigned_to_nat(1024u);
v___x_1793_ = lean_nat_dec_le(v___x_1792_, v_prec_1784_);
if (v___x_1793_ == 0)
{
lean_object* v___x_1794_; 
v___x_1794_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_1786_ = v___x_1794_;
goto v___jp_1785_;
}
else
{
lean_object* v___x_1795_; 
v___x_1795_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_1786_ = v___x_1795_;
goto v___jp_1785_;
}
}
case 1:
{
lean_object* v_val_1796_; lean_object* v___y_1798_; lean_object* v___x_1807_; uint8_t v___x_1808_; 
lean_dec_ref(v_inst_1782_);
v_val_1796_ = lean_ctor_get(v_x_1783_, 0);
lean_inc(v_val_1796_);
lean_dec_ref_known(v_x_1783_, 1);
v___x_1807_ = lean_unsigned_to_nat(1024u);
v___x_1808_ = lean_nat_dec_le(v___x_1807_, v_prec_1784_);
if (v___x_1808_ == 0)
{
lean_object* v___x_1809_; 
v___x_1809_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_1798_ = v___x_1809_;
goto v___jp_1797_;
}
else
{
lean_object* v___x_1810_; 
v___x_1810_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_1798_ = v___x_1810_;
goto v___jp_1797_;
}
v___jp_1797_:
{
lean_object* v___x_1799_; lean_object* v___x_1800_; lean_object* v___x_1801_; lean_object* v___x_1802_; lean_object* v___x_1803_; uint8_t v___x_1804_; lean_object* v___x_1805_; lean_object* v___x_1806_; 
v___x_1799_ = ((lean_object*)(lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__4));
v___x_1800_ = lean_unsigned_to_nat(1024u);
v___x_1801_ = lean_apply_2(v_inst_1781_, v_val_1796_, v___x_1800_);
v___x_1802_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_1802_, 0, v___x_1799_);
lean_ctor_set(v___x_1802_, 1, v___x_1801_);
lean_inc(v___y_1798_);
v___x_1803_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_1803_, 0, v___y_1798_);
lean_ctor_set(v___x_1803_, 1, v___x_1802_);
v___x_1804_ = 0;
v___x_1805_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_1805_, 0, v___x_1803_);
lean_ctor_set_uint8(v___x_1805_, sizeof(void*)*1, v___x_1804_);
v___x_1806_ = l_Repr_addAppParen(v___x_1805_, v_prec_1784_);
return v___x_1806_;
}
}
default: 
{
lean_object* v_val_1811_; lean_object* v___y_1813_; lean_object* v___x_1822_; uint8_t v___x_1823_; 
lean_dec_ref(v_inst_1781_);
v_val_1811_ = lean_ctor_get(v_x_1783_, 0);
lean_inc(v_val_1811_);
lean_dec_ref_known(v_x_1783_, 1);
v___x_1822_ = lean_unsigned_to_nat(1024u);
v___x_1823_ = lean_nat_dec_le(v___x_1822_, v_prec_1784_);
if (v___x_1823_ == 0)
{
lean_object* v___x_1824_; 
v___x_1824_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__10, &lp_z__air_ZAir_instReprFault_repr___closed__10_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__10);
v___y_1813_ = v___x_1824_;
goto v___jp_1812_;
}
else
{
lean_object* v___x_1825_; 
v___x_1825_ = lean_obj_once(&lp_z__air_ZAir_instReprFault_repr___closed__11, &lp_z__air_ZAir_instReprFault_repr___closed__11_once, _init_lp_z__air_ZAir_instReprFault_repr___closed__11);
v___y_1813_ = v___x_1825_;
goto v___jp_1812_;
}
v___jp_1812_:
{
lean_object* v___x_1814_; lean_object* v___x_1815_; lean_object* v___x_1816_; lean_object* v___x_1817_; lean_object* v___x_1818_; uint8_t v___x_1819_; lean_object* v___x_1820_; lean_object* v___x_1821_; 
v___x_1814_ = ((lean_object*)(lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__7));
v___x_1815_ = lean_unsigned_to_nat(1024u);
v___x_1816_ = lean_apply_2(v_inst_1782_, v_val_1811_, v___x_1815_);
v___x_1817_ = lean_alloc_ctor(5, 2, 0);
lean_ctor_set(v___x_1817_, 0, v___x_1814_);
lean_ctor_set(v___x_1817_, 1, v___x_1816_);
lean_inc(v___y_1813_);
v___x_1818_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_1818_, 0, v___y_1813_);
lean_ctor_set(v___x_1818_, 1, v___x_1817_);
v___x_1819_ = 0;
v___x_1820_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_1820_, 0, v___x_1818_);
lean_ctor_set_uint8(v___x_1820_, sizeof(void*)*1, v___x_1819_);
v___x_1821_ = l_Repr_addAppParen(v___x_1820_, v_prec_1784_);
return v___x_1821_;
}
}
}
v___jp_1785_:
{
lean_object* v___x_1787_; lean_object* v___x_1788_; uint8_t v___x_1789_; lean_object* v___x_1790_; lean_object* v___x_1791_; 
v___x_1787_ = ((lean_object*)(lp_z__air_ZAir_instReprLoopStep_repr___redArg___closed__1));
lean_inc(v___y_1786_);
v___x_1788_ = lean_alloc_ctor(4, 2, 0);
lean_ctor_set(v___x_1788_, 0, v___y_1786_);
lean_ctor_set(v___x_1788_, 1, v___x_1787_);
v___x_1789_ = 0;
v___x_1790_ = lean_alloc_ctor(6, 1, 1);
lean_ctor_set(v___x_1790_, 0, v___x_1788_);
lean_ctor_set_uint8(v___x_1790_, sizeof(void*)*1, v___x_1789_);
v___x_1791_ = l_Repr_addAppParen(v___x_1790_, v_prec_1784_);
return v___x_1791_;
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___redArg___boxed(lean_object* v_inst_1826_, lean_object* v_inst_1827_, lean_object* v_x_1828_, lean_object* v_prec_1829_){
_start:
{
lean_object* v_res_1830_; 
v_res_1830_ = lp_z__air_ZAir_instReprLoopStep_repr___redArg(v_inst_1826_, v_inst_1827_, v_x_1828_, v_prec_1829_);
lean_dec(v_prec_1829_);
return v_res_1830_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr(lean_object* v_00_u03b2_1831_, lean_object* v_00_u03c1_1832_, lean_object* v_inst_1833_, lean_object* v_inst_1834_, lean_object* v_x_1835_, lean_object* v_prec_1836_){
_start:
{
lean_object* v___x_1837_; 
v___x_1837_ = lp_z__air_ZAir_instReprLoopStep_repr___redArg(v_inst_1833_, v_inst_1834_, v_x_1835_, v_prec_1836_);
return v___x_1837_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep_repr___boxed(lean_object* v_00_u03b2_1838_, lean_object* v_00_u03c1_1839_, lean_object* v_inst_1840_, lean_object* v_inst_1841_, lean_object* v_x_1842_, lean_object* v_prec_1843_){
_start:
{
lean_object* v_res_1844_; 
v_res_1844_ = lp_z__air_ZAir_instReprLoopStep_repr(v_00_u03b2_1838_, v_00_u03c1_1839_, v_inst_1840_, v_inst_1841_, v_x_1842_, v_prec_1843_);
lean_dec(v_prec_1843_);
return v_res_1844_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep___redArg(lean_object* v_inst_1845_, lean_object* v_inst_1846_){
_start:
{
lean_object* v___x_1847_; 
v___x_1847_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprLoopStep_repr___boxed), 6, 4);
lean_closure_set(v___x_1847_, 0, lean_box(0));
lean_closure_set(v___x_1847_, 1, lean_box(0));
lean_closure_set(v___x_1847_, 2, v_inst_1845_);
lean_closure_set(v___x_1847_, 3, v_inst_1846_);
return v___x_1847_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instReprLoopStep(lean_object* v_00_u03b2_1848_, lean_object* v_00_u03c1_1849_, lean_object* v_inst_1850_, lean_object* v_inst_1851_){
_start:
{
lean_object* v___x_1852_; 
v___x_1852_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instReprLoopStep_repr___boxed), 6, 4);
lean_closure_set(v___x_1852_, 0, lean_box(0));
lean_closure_set(v___x_1852_, 1, lean_box(0));
lean_closure_set(v___x_1852_, 2, v_inst_1850_);
lean_closure_set(v___x_1852_, 3, v_inst_1851_);
return v___x_1852_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqLoopStep_beq___redArg(lean_object* v_inst_1853_, lean_object* v_inst_1854_, lean_object* v_x_1855_, lean_object* v_x_1856_){
_start:
{
switch(lean_obj_tag(v_x_1855_))
{
case 0:
{
lean_dec_ref(v_inst_1854_);
lean_dec_ref(v_inst_1853_);
if (lean_obj_tag(v_x_1856_) == 0)
{
uint8_t v___x_1857_; 
v___x_1857_ = 1;
return v___x_1857_;
}
else
{
uint8_t v___x_1858_; 
lean_dec(v_x_1856_);
v___x_1858_ = 0;
return v___x_1858_;
}
}
case 1:
{
lean_dec_ref(v_inst_1854_);
if (lean_obj_tag(v_x_1856_) == 1)
{
lean_object* v_val_1859_; lean_object* v_val_1860_; lean_object* v___x_1861_; uint8_t v___x_1862_; 
v_val_1859_ = lean_ctor_get(v_x_1855_, 0);
lean_inc(v_val_1859_);
lean_dec_ref_known(v_x_1855_, 1);
v_val_1860_ = lean_ctor_get(v_x_1856_, 0);
lean_inc(v_val_1860_);
lean_dec_ref_known(v_x_1856_, 1);
v___x_1861_ = lean_apply_2(v_inst_1853_, v_val_1859_, v_val_1860_);
v___x_1862_ = lean_unbox(v___x_1861_);
return v___x_1862_;
}
else
{
uint8_t v___x_1863_; 
lean_dec_ref_known(v_x_1855_, 1);
lean_dec(v_x_1856_);
lean_dec_ref(v_inst_1853_);
v___x_1863_ = 0;
return v___x_1863_;
}
}
default: 
{
lean_dec_ref(v_inst_1853_);
if (lean_obj_tag(v_x_1856_) == 2)
{
lean_object* v_val_1864_; lean_object* v_val_1865_; lean_object* v___x_1866_; uint8_t v___x_1867_; 
v_val_1864_ = lean_ctor_get(v_x_1855_, 0);
lean_inc(v_val_1864_);
lean_dec_ref_known(v_x_1855_, 1);
v_val_1865_ = lean_ctor_get(v_x_1856_, 0);
lean_inc(v_val_1865_);
lean_dec_ref_known(v_x_1856_, 1);
v___x_1866_ = lean_apply_2(v_inst_1854_, v_val_1864_, v_val_1865_);
v___x_1867_ = lean_unbox(v___x_1866_);
return v___x_1867_;
}
else
{
uint8_t v___x_1868_; 
lean_dec_ref_known(v_x_1855_, 1);
lean_dec(v_x_1856_);
lean_dec_ref(v_inst_1854_);
v___x_1868_ = 0;
return v___x_1868_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep_beq___redArg___boxed(lean_object* v_inst_1869_, lean_object* v_inst_1870_, lean_object* v_x_1871_, lean_object* v_x_1872_){
_start:
{
uint8_t v_res_1873_; lean_object* v_r_1874_; 
v_res_1873_ = lp_z__air_ZAir_instBEqLoopStep_beq___redArg(v_inst_1869_, v_inst_1870_, v_x_1871_, v_x_1872_);
v_r_1874_ = lean_box(v_res_1873_);
return v_r_1874_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instBEqLoopStep_beq(lean_object* v_00_u03b2_1875_, lean_object* v_00_u03c1_1876_, lean_object* v_inst_1877_, lean_object* v_inst_1878_, lean_object* v_x_1879_, lean_object* v_x_1880_){
_start:
{
uint8_t v___x_1881_; 
v___x_1881_ = lp_z__air_ZAir_instBEqLoopStep_beq___redArg(v_inst_1877_, v_inst_1878_, v_x_1879_, v_x_1880_);
return v___x_1881_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep_beq___boxed(lean_object* v_00_u03b2_1882_, lean_object* v_00_u03c1_1883_, lean_object* v_inst_1884_, lean_object* v_inst_1885_, lean_object* v_x_1886_, lean_object* v_x_1887_){
_start:
{
uint8_t v_res_1888_; lean_object* v_r_1889_; 
v_res_1888_ = lp_z__air_ZAir_instBEqLoopStep_beq(v_00_u03b2_1882_, v_00_u03c1_1883_, v_inst_1884_, v_inst_1885_, v_x_1886_, v_x_1887_);
v_r_1889_ = lean_box(v_res_1888_);
return v_r_1889_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep___redArg(lean_object* v_inst_1890_, lean_object* v_inst_1891_){
_start:
{
lean_object* v___x_1892_; 
v___x_1892_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqLoopStep_beq___boxed), 6, 4);
lean_closure_set(v___x_1892_, 0, lean_box(0));
lean_closure_set(v___x_1892_, 1, lean_box(0));
lean_closure_set(v___x_1892_, 2, v_inst_1890_);
lean_closure_set(v___x_1892_, 3, v_inst_1891_);
return v___x_1892_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instBEqLoopStep(lean_object* v_00_u03b2_1893_, lean_object* v_00_u03c1_1894_, lean_object* v_inst_1895_, lean_object* v_inst_1896_){
_start:
{
lean_object* v___x_1897_; 
v___x_1897_ = lean_alloc_closure((void*)(lp_z__air_ZAir_instBEqLoopStep_beq___boxed), 6, 4);
lean_closure_set(v___x_1897_, 0, lean_box(0));
lean_closure_set(v___x_1897_, 1, lean_box(0));
lean_closure_set(v___x_1897_, 2, v_inst_1895_);
lean_closure_set(v___x_1897_, 3, v_inst_1896_);
return v___x_1897_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(lean_object* v_inst_1898_, lean_object* v_inst_1899_, lean_object* v_x_1900_, lean_object* v_x_1901_){
_start:
{
switch(lean_obj_tag(v_x_1900_))
{
case 0:
{
lean_dec_ref(v_inst_1899_);
lean_dec_ref(v_inst_1898_);
if (lean_obj_tag(v_x_1901_) == 0)
{
uint8_t v___x_1902_; 
v___x_1902_ = 1;
return v___x_1902_;
}
else
{
uint8_t v___x_1903_; 
lean_dec(v_x_1901_);
v___x_1903_ = 0;
return v___x_1903_;
}
}
case 1:
{
lean_dec_ref(v_inst_1899_);
if (lean_obj_tag(v_x_1901_) == 1)
{
lean_object* v_val_1904_; lean_object* v_val_1905_; lean_object* v___x_1906_; uint8_t v___x_1907_; 
v_val_1904_ = lean_ctor_get(v_x_1900_, 0);
lean_inc(v_val_1904_);
lean_dec_ref_known(v_x_1900_, 1);
v_val_1905_ = lean_ctor_get(v_x_1901_, 0);
lean_inc(v_val_1905_);
lean_dec_ref_known(v_x_1901_, 1);
v___x_1906_ = lean_apply_2(v_inst_1898_, v_val_1904_, v_val_1905_);
v___x_1907_ = lean_unbox(v___x_1906_);
return v___x_1907_;
}
else
{
uint8_t v___x_1908_; 
lean_dec_ref_known(v_x_1900_, 1);
lean_dec(v_x_1901_);
lean_dec_ref(v_inst_1898_);
v___x_1908_ = 0;
return v___x_1908_;
}
}
default: 
{
lean_dec_ref(v_inst_1898_);
if (lean_obj_tag(v_x_1901_) == 2)
{
lean_object* v_val_1909_; lean_object* v_val_1910_; lean_object* v___x_1911_; uint8_t v___x_1912_; 
v_val_1909_ = lean_ctor_get(v_x_1900_, 0);
lean_inc(v_val_1909_);
lean_dec_ref_known(v_x_1900_, 1);
v_val_1910_ = lean_ctor_get(v_x_1901_, 0);
lean_inc(v_val_1910_);
lean_dec_ref_known(v_x_1901_, 1);
v___x_1911_ = lean_apply_2(v_inst_1899_, v_val_1909_, v_val_1910_);
v___x_1912_ = lean_unbox(v___x_1911_);
return v___x_1912_;
}
else
{
uint8_t v___x_1913_; 
lean_dec_ref_known(v_x_1900_, 1);
lean_dec(v_x_1901_);
lean_dec_ref(v_inst_1899_);
v___x_1913_ = 0;
return v___x_1913_;
}
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg___boxed(lean_object* v_inst_1914_, lean_object* v_inst_1915_, lean_object* v_x_1916_, lean_object* v_x_1917_){
_start:
{
uint8_t v_res_1918_; lean_object* v_r_1919_; 
v_res_1918_ = lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(v_inst_1914_, v_inst_1915_, v_x_1916_, v_x_1917_);
v_r_1919_ = lean_box(v_res_1918_);
return v_r_1919_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep_decEq(lean_object* v_00_u03b2_1920_, lean_object* v_00_u03c1_1921_, lean_object* v_inst_1922_, lean_object* v_inst_1923_, lean_object* v_x_1924_, lean_object* v_x_1925_){
_start:
{
uint8_t v___x_1926_; 
v___x_1926_ = lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(v_inst_1922_, v_inst_1923_, v_x_1924_, v_x_1925_);
return v___x_1926_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep_decEq___boxed(lean_object* v_00_u03b2_1927_, lean_object* v_00_u03c1_1928_, lean_object* v_inst_1929_, lean_object* v_inst_1930_, lean_object* v_x_1931_, lean_object* v_x_1932_){
_start:
{
uint8_t v_res_1933_; lean_object* v_r_1934_; 
v_res_1933_ = lp_z__air_ZAir_instDecidableEqLoopStep_decEq(v_00_u03b2_1927_, v_00_u03c1_1928_, v_inst_1929_, v_inst_1930_, v_x_1931_, v_x_1932_);
v_r_1934_ = lean_box(v_res_1933_);
return v_r_1934_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep___redArg(lean_object* v_inst_1935_, lean_object* v_inst_1936_, lean_object* v_x_1937_, lean_object* v_x_1938_){
_start:
{
uint8_t v___x_1939_; 
v___x_1939_ = lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(v_inst_1935_, v_inst_1936_, v_x_1937_, v_x_1938_);
return v___x_1939_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep___redArg___boxed(lean_object* v_inst_1940_, lean_object* v_inst_1941_, lean_object* v_x_1942_, lean_object* v_x_1943_){
_start:
{
uint8_t v_res_1944_; lean_object* v_r_1945_; 
v_res_1944_ = lp_z__air_ZAir_instDecidableEqLoopStep___redArg(v_inst_1940_, v_inst_1941_, v_x_1942_, v_x_1943_);
v_r_1945_ = lean_box(v_res_1944_);
return v_r_1945_;
}
}
LEAN_EXPORT uint8_t lp_z__air_ZAir_instDecidableEqLoopStep(lean_object* v_00_u03b2_1946_, lean_object* v_00_u03c1_1947_, lean_object* v_inst_1948_, lean_object* v_inst_1949_, lean_object* v_x_1950_, lean_object* v_x_1951_){
_start:
{
uint8_t v___x_1952_; 
v___x_1952_ = lp_z__air_ZAir_instDecidableEqLoopStep_decEq___redArg(v_inst_1948_, v_inst_1949_, v_x_1950_, v_x_1951_);
return v___x_1952_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_instDecidableEqLoopStep___boxed(lean_object* v_00_u03b2_1953_, lean_object* v_00_u03c1_1954_, lean_object* v_inst_1955_, lean_object* v_inst_1956_, lean_object* v_x_1957_, lean_object* v_x_1958_){
_start:
{
uint8_t v_res_1959_; lean_object* v_r_1960_; 
v_res_1959_ = lp_z__air_ZAir_instDecidableEqLoopStep(v_00_u03b2_1953_, v_00_u03c1_1954_, v_inst_1955_, v_inst_1956_, v_x_1957_, v_x_1958_);
v_r_1960_ = lean_box(v_res_1959_);
return v_r_1960_;
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_loopFuel___redArg(lean_object* v_fuel_1963_, lean_object* v_body_1964_, lean_object* v_a_1965_){
_start:
{
lean_object* v_zero_1966_; uint8_t v_isZero_1967_; 
v_zero_1966_ = lean_unsigned_to_nat(0u);
v_isZero_1967_ = lean_nat_dec_eq(v_fuel_1963_, v_zero_1966_);
if (v_isZero_1967_ == 1)
{
lean_object* v___x_1968_; 
lean_dec_ref(v_a_1965_);
lean_dec_ref(v_body_1964_);
lean_dec(v_fuel_1963_);
v___x_1968_ = ((lean_object*)(lp_z__air_ZAir_loopFuel___redArg___closed__0));
return v___x_1968_;
}
else
{
lean_object* v___x_1969_; 
lean_inc_ref(v_body_1964_);
v___x_1969_ = lean_apply_1(v_body_1964_, v_a_1965_);
if (lean_obj_tag(v___x_1969_) == 0)
{
lean_object* v_val_1970_; lean_object* v_fst_1971_; 
v_val_1970_ = lean_ctor_get(v___x_1969_, 0);
lean_inc(v_val_1970_);
v_fst_1971_ = lean_ctor_get(v_val_1970_, 0);
if (lean_obj_tag(v_fst_1971_) == 0)
{
lean_object* v_snd_1972_; lean_object* v_one_1973_; lean_object* v_n_1974_; 
lean_dec_ref_known(v___x_1969_, 1);
v_snd_1972_ = lean_ctor_get(v_val_1970_, 1);
lean_inc(v_snd_1972_);
lean_dec(v_val_1970_);
v_one_1973_ = lean_unsigned_to_nat(1u);
v_n_1974_ = lean_nat_sub(v_fuel_1963_, v_one_1973_);
lean_dec(v_fuel_1963_);
v_fuel_1963_ = v_n_1974_;
v_a_1965_ = v_snd_1972_;
goto _start;
}
else
{
lean_dec(v_val_1970_);
lean_dec_ref(v_body_1964_);
lean_dec(v_fuel_1963_);
return v___x_1969_;
}
}
else
{
lean_dec_ref(v_body_1964_);
lean_dec(v_fuel_1963_);
return v___x_1969_;
}
}
}
}
LEAN_EXPORT lean_object* lp_z__air_ZAir_loopFuel(lean_object* v_00_u03b2_1976_, lean_object* v_00_u03c1_1977_, lean_object* v_fuel_1978_, lean_object* v_body_1979_, lean_object* v_a_1980_){
_start:
{
lean_object* v___x_1981_; 
v___x_1981_ = lp_z__air_ZAir_loopFuel___redArg(v_fuel_1978_, v_body_1979_, v_a_1980_);
return v___x_1981_;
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
