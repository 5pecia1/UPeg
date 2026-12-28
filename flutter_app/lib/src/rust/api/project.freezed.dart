// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'project.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ProjectOpenDto {

 ProjectDefinitionDto? get definition;
/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ProjectOpenDtoCopyWith<ProjectOpenDto> get copyWith => _$ProjectOpenDtoCopyWithImpl<ProjectOpenDto>(this as ProjectOpenDto, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ProjectOpenDto&&(identical(other.definition, definition) || other.definition == definition));
}


@override
int get hashCode => Object.hash(runtimeType,definition);

@override
String toString() {
  return 'ProjectOpenDto(definition: $definition)';
}


}

/// @nodoc
abstract mixin class $ProjectOpenDtoCopyWith<$Res>  {
  factory $ProjectOpenDtoCopyWith(ProjectOpenDto value, $Res Function(ProjectOpenDto) _then) = _$ProjectOpenDtoCopyWithImpl;
@useResult
$Res call({
 ProjectDefinitionDto definition
});




}
/// @nodoc
class _$ProjectOpenDtoCopyWithImpl<$Res>
    implements $ProjectOpenDtoCopyWith<$Res> {
  _$ProjectOpenDtoCopyWithImpl(this._self, this._then);

  final ProjectOpenDto _self;
  final $Res Function(ProjectOpenDto) _then;

/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? definition = null,}) {
  return _then(_self.copyWith(
definition: null == definition ? _self.definition! : definition // ignore: cast_nullable_to_non_nullable
as ProjectDefinitionDto,
  ));
}

}


/// Adds pattern-matching-related methods to [ProjectOpenDto].
extension ProjectOpenDtoPatterns on ProjectOpenDto {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( ProjectOpenDto_NeedsChoices value)?  needsChoices,TResult Function( ProjectOpenDto_Activated value)?  activated,required TResult orElse(),}){
final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices() when needsChoices != null:
return needsChoices(_that);case ProjectOpenDto_Activated() when activated != null:
return activated(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( ProjectOpenDto_NeedsChoices value)  needsChoices,required TResult Function( ProjectOpenDto_Activated value)  activated,}){
final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices():
return needsChoices(_that);case ProjectOpenDto_Activated():
return activated(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( ProjectOpenDto_NeedsChoices value)?  needsChoices,TResult? Function( ProjectOpenDto_Activated value)?  activated,}){
final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices() when needsChoices != null:
return needsChoices(_that);case ProjectOpenDto_Activated() when activated != null:
return activated(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( ProjectDefinitionDto definition)?  needsChoices,TResult Function( ProjectActivationDto activation,  ProjectDefinitionDto? definition)?  activated,required TResult orElse(),}) {final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices() when needsChoices != null:
return needsChoices(_that.definition);case ProjectOpenDto_Activated() when activated != null:
return activated(_that.activation,_that.definition);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( ProjectDefinitionDto definition)  needsChoices,required TResult Function( ProjectActivationDto activation,  ProjectDefinitionDto? definition)  activated,}) {final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices():
return needsChoices(_that.definition);case ProjectOpenDto_Activated():
return activated(_that.activation,_that.definition);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( ProjectDefinitionDto definition)?  needsChoices,TResult? Function( ProjectActivationDto activation,  ProjectDefinitionDto? definition)?  activated,}) {final _that = this;
switch (_that) {
case ProjectOpenDto_NeedsChoices() when needsChoices != null:
return needsChoices(_that.definition);case ProjectOpenDto_Activated() when activated != null:
return activated(_that.activation,_that.definition);case _:
  return null;

}
}

}

/// @nodoc


class ProjectOpenDto_NeedsChoices extends ProjectOpenDto {
  const ProjectOpenDto_NeedsChoices({required this.definition}): super._();


@override final  ProjectDefinitionDto definition;

/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ProjectOpenDto_NeedsChoicesCopyWith<ProjectOpenDto_NeedsChoices> get copyWith => _$ProjectOpenDto_NeedsChoicesCopyWithImpl<ProjectOpenDto_NeedsChoices>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ProjectOpenDto_NeedsChoices&&(identical(other.definition, definition) || other.definition == definition));
}


@override
int get hashCode => Object.hash(runtimeType,definition);

@override
String toString() {
  return 'ProjectOpenDto.needsChoices(definition: $definition)';
}


}

/// @nodoc
abstract mixin class $ProjectOpenDto_NeedsChoicesCopyWith<$Res> implements $ProjectOpenDtoCopyWith<$Res> {
  factory $ProjectOpenDto_NeedsChoicesCopyWith(ProjectOpenDto_NeedsChoices value, $Res Function(ProjectOpenDto_NeedsChoices) _then) = _$ProjectOpenDto_NeedsChoicesCopyWithImpl;
@override @useResult
$Res call({
 ProjectDefinitionDto definition
});




}
/// @nodoc
class _$ProjectOpenDto_NeedsChoicesCopyWithImpl<$Res>
    implements $ProjectOpenDto_NeedsChoicesCopyWith<$Res> {
  _$ProjectOpenDto_NeedsChoicesCopyWithImpl(this._self, this._then);

  final ProjectOpenDto_NeedsChoices _self;
  final $Res Function(ProjectOpenDto_NeedsChoices) _then;

/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? definition = null,}) {
  return _then(ProjectOpenDto_NeedsChoices(
definition: null == definition ? _self.definition : definition // ignore: cast_nullable_to_non_nullable
as ProjectDefinitionDto,
  ));
}


}

/// @nodoc


class ProjectOpenDto_Activated extends ProjectOpenDto {
  const ProjectOpenDto_Activated({required this.activation, this.definition}): super._();


 final  ProjectActivationDto activation;
@override final  ProjectDefinitionDto? definition;

/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ProjectOpenDto_ActivatedCopyWith<ProjectOpenDto_Activated> get copyWith => _$ProjectOpenDto_ActivatedCopyWithImpl<ProjectOpenDto_Activated>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ProjectOpenDto_Activated&&(identical(other.activation, activation) || other.activation == activation)&&(identical(other.definition, definition) || other.definition == definition));
}


@override
int get hashCode => Object.hash(runtimeType,activation,definition);

@override
String toString() {
  return 'ProjectOpenDto.activated(activation: $activation, definition: $definition)';
}


}

/// @nodoc
abstract mixin class $ProjectOpenDto_ActivatedCopyWith<$Res> implements $ProjectOpenDtoCopyWith<$Res> {
  factory $ProjectOpenDto_ActivatedCopyWith(ProjectOpenDto_Activated value, $Res Function(ProjectOpenDto_Activated) _then) = _$ProjectOpenDto_ActivatedCopyWithImpl;
@override @useResult
$Res call({
 ProjectActivationDto activation, ProjectDefinitionDto? definition
});




}
/// @nodoc
class _$ProjectOpenDto_ActivatedCopyWithImpl<$Res>
    implements $ProjectOpenDto_ActivatedCopyWith<$Res> {
  _$ProjectOpenDto_ActivatedCopyWithImpl(this._self, this._then);

  final ProjectOpenDto_Activated _self;
  final $Res Function(ProjectOpenDto_Activated) _then;

/// Create a copy of ProjectOpenDto
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? activation = null,Object? definition = freezed,}) {
  return _then(ProjectOpenDto_Activated(
activation: null == activation ? _self.activation : activation // ignore: cast_nullable_to_non_nullable
as ProjectActivationDto,definition: freezed == definition ? _self.definition : definition // ignore: cast_nullable_to_non_nullable
as ProjectDefinitionDto?,
  ));
}


}

// dart format on
