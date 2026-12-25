import 'package:flutter/widgets.dart';

import '../../../core/localization/l10n.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../domain/starter_recipe.dart';
import '../domain/starter_batch.dart';

extension StarterBatchCopy on StarterBatch {
  String title(AppLocalizations l) => switch (this) {
    ToastBatch(eggs: 1) => l.toastOneTitle,
    _ => template.recipe.title(l),
  };

  String? extraWeight(BuildContext context, Product item, int count) {
    if (item != Product.bread && item != Product.eggs && item != Product.oil) {
      return null;
    }
    final grams = decigrams[item]! * count / 10;
    final l = context.l10n;
    if (item == Product.oil) {
      return l.starterOilMass(formatRecipeNumber(context, grams));
    }
    return l.starterGrams(grams.toInt());
  }

  List<String> steps(AppLocalizations l) {
    final batch = this;
    if (batch is! ToastBatch) return template.recipe.steps(l);
    return [
      batch.eggs * servings == 1 ? l.toastSinglePrep : l.dishToastOne,
      batch.eggs * servings == 1 ? l.toastSinglePoach : l.dishToastTwo,
      batch.eggs == 1 ? l.toastOneFinish : l.dishToastThree,
    ];
  }
}

String? starterIngredientName(AppLocalizations l, String id) =>
    starterProduct(id)?.recipeLabel(l);

extension ProductLabel on Product {
  String recipeLabel(AppLocalizations l) => switch (this) {
    Product.bread => l.toastBreadName,
    Product.eggs => l.toastEggName,
    Product.avocado => l.toastAvocadoName,
    _ => fullLabel(l),
  };

  String label(AppLocalizations l) => switch (this) {
    Product.eggs => l.itemEggs,
    Product.tomato => l.itemTomato,
    Product.bread => l.itemBread,
    Product.avocado => l.itemAvocado,
    Product.chicken => l.itemChicken,
    Product.cucumber => l.itemCucumber,
    Product.oats => l.itemOats,
    Product.banana => l.itemBanana,
    Product.yogurt => l.itemYogurt,
    Product.rice => l.itemRice,
    Product.pasta => l.itemPasta,
    Product.berries => l.itemBerries,
    Product.broccoli => l.itemBroccoli,
    Product.salmon => l.itemSalmon,
    Product.chickpeas => l.itemChickpeas,
    Product.apple => l.itemApple,
    Product.hummus => l.itemHummus,
    Product.carrot => l.itemCarrot,
    Product.buckwheat => l.itemBuckwheat,
    Product.tofu => l.itemTofu,
    Product.granola => l.itemGranola,
    Product.edamame => l.itemEdamame,
    Product.mango => l.itemMango,
    Product.chia => l.itemChia,
    Product.oil => l.itemOil,
    Product.water => l.itemWater,
  };

  String fullLabel(AppLocalizations l) => switch (this) {
    Product.chickpeas => l.starterCookedChickpeas,
    Product.chicken => l.starterChickenFillet,
    Product.rice => l.starterDryRice,
    Product.pasta => l.starterDryPasta,
    Product.buckwheat => l.starterDryBuckwheat,
    Product.edamame => l.starterShelledEdamame,
    Product.salmon => l.starterSalmonFillet,
    _ => label(l),
  };
}

extension PortionLabel on Portion {
  String quantity(AppLocalizations l, int servings) => switch (measure) {
    Measure.grams => l.starterGrams(amount * servings),
    Measure.ml => l.starterMl(amount * servings),
    Measure.slices => l.starterSlices(amount * servings),
    Measure.pieces => l.starterPieces(amount * servings),
  };
}

extension StarterCopy on StarterRecipe {
  String title(AppLocalizations l) => switch (this) {
    StarterRecipe.toast => l.dishToast,
    StarterRecipe.oatmeal => l.dishOatmeal,
    StarterRecipe.riceBowl => l.dishRiceBowl,
    StarterRecipe.chickpeaSalad => l.dishChickpeaSalad,
    StarterRecipe.pastaDish => l.dishPastaDish,
    StarterRecipe.yogurtBowl => l.dishYogurtBowl,
    StarterRecipe.greens => l.dishGreens,
    StarterRecipe.hummusToast => l.dishHummusToast,
    StarterRecipe.soup => l.dishSoup,
    StarterRecipe.salmonBowl => l.dishSalmonBowl,
    StarterRecipe.fruit => l.dishFruit,
    StarterRecipe.tofuBowl => l.dishTofuBowl,
    StarterRecipe.mangoBowl => l.dishMangoBowl,
  };

  List<String> steps(AppLocalizations l) => switch (this) {
    StarterRecipe.toast => [l.dishToastOne, l.dishToastTwo, l.dishToastThree],
    StarterRecipe.oatmeal => [
      l.dishOatmealOne,
      l.dishOatmealTwo,
      l.dishOatmealThree,
    ],
    StarterRecipe.riceBowl => [
      l.dishRiceBowlOne,
      l.dishRiceBowlTwo,
      l.dishRiceBowlThree,
    ],
    StarterRecipe.chickpeaSalad => [
      l.dishChickpeaSaladOne,
      l.dishChickpeaSaladTwo,
      l.dishChickpeaSaladThree,
    ],
    StarterRecipe.pastaDish => [
      l.dishPastaDishOne,
      l.dishPastaDishTwo,
      l.dishPastaDishThree,
    ],
    StarterRecipe.yogurtBowl => [
      l.dishYogurtBowlOne,
      l.dishYogurtBowlTwo,
      l.dishYogurtBowlThree,
    ],
    StarterRecipe.greens => [
      l.dishGreensOne,
      l.dishGreensTwo,
      l.dishGreensThree,
    ],
    StarterRecipe.hummusToast => [
      l.dishHummusToastOne,
      l.dishHummusToastTwo,
      l.dishHummusToastThree,
    ],
    StarterRecipe.soup => [l.dishSoupOne, l.dishSoupTwo, l.dishSoupThree],
    StarterRecipe.salmonBowl => [
      l.dishSalmonBowlOne,
      l.dishSalmonBowlTwo,
      l.dishSalmonBowlThree,
    ],
    StarterRecipe.fruit => [l.dishFruitOne, l.dishFruitTwo, l.dishFruitThree],
    StarterRecipe.tofuBowl => [
      l.dishTofuBowlOne,
      l.dishTofuBowlTwo,
      l.dishTofuBowlThree,
    ],
    StarterRecipe.mangoBowl => [
      l.dishMangoBowlOne,
      l.dishMangoBowlTwo,
      l.dishMangoBowlThree,
    ],
  };
}
