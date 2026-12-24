import '../../../l10n/generated/app_localizations.dart';
import '../domain/starter_recipe.dart';
import '../domain/toast_batch.dart';

extension ToastCopy on ToastBatch {
  String title(AppLocalizations l) => eggs == 1 ? l.toastOneTitle : l.dishToast;

  List<String> steps(AppLocalizations l) => [
    eggs * servings == 1 ? l.toastSinglePrep : l.dishToastOne,
    eggs * servings == 1 ? l.toastSinglePoach : l.dishToastTwo,
    eggs == 1 ? l.toastOneFinish : l.dishToastThree,
  ];
}

String? toastIngredientName(AppLocalizations l, String id) {
  if (id == toastProductIds['bread']) return l.toastBreadName;
  if (id == toastProductIds['eggs']) return l.toastEggName;
  if (id == toastProductIds['avocado']) return l.toastAvocadoName;
  return null;
}

extension ProductLabel on Product {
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
