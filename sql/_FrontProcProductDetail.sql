SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _FrontProcProductDetail
   Düzeltilen SQL injection noktaları:
     1) @DBName       : 15 USE + 6 adet DB.dbo.Tablo + Tran 5'teki [..] kullanımı -> QUOTENAME (@DBNameQ).
     2) @LanguageCode : 31 yerde metin içine ham ekleniyordu -> tek tırnak kaçışlı (@LanguageCodeS).
     3) @degerler     : Tran 6 / 7'de ayrılan değerler tırnaksız ekleniyordu -> sayısal karakter kontrolü.
     4) @CustomerGroupIDs : Tran 27 'IN (...)' içine tırnaksız ekleniyordu -> rakam/virgül/boşluk kontrolü.
     5) @Expiry       : Tran 27'de metin içinde -> tek tırnak kaçışlı.
   Güvenli bulunanlar: @ProductID/@CustomerID/@CompanyID/@CustomerGroupID/@CurrencyID/@TaxInRatio/@PriceDecimal
     (sayısal/GUID tipler), iskonto oranları (decimal), @DiscountOptionString (sabit metin).
     Tran 500'deki @Expiry tırnaksız eklenir ama önceki "isnull(@Expiry,0)<>0" karşılaştırması sayıya çevrilemeyen
     değerde hata verip işlemi durdurduğu için yalnız tamsayı geçebilir; değiştirilmedi.
   Dönen kolonlar ve sonuç kümeleri değiştirilmedi.
   NOT (gereksiz): kullanılmayan parametreler: @CampaignID, @PriceBy, @VariationKeyID, @ShowStock, @UsePreviousNextImages,
        @DiscountType, @ShowAllVaritionPrices, @GetFilter, @ProductVariationID, @Newvariation, @ShowRelatedVehicle, @UserAccountID.
   NOT (gereksiz): kullanılmayan değişkenler: @SQL1a, @Decimal, @value5; @SQL3a, @SQL3b, @SQL4a hep boş ('') ve sadece birleştiriliyor.
   ================================================================================================== */
ALTER PROC [dbo].[_FrontProcProductDetail]
@DBName				SYSNAME,
@Trantype			INT,
@CampaignID			INT=0,
@ProductID			INT,
@LanguageCode		VARCHAR(3),
@degerler			VARCHAR(250)=null,
@CustomerID			UNIQUEIDENTIFIER,
@CustomerGroupID	INT,
@PriceBy			VARCHAR(250)=null,
@CurrencyID			int=0,
@VariationKeyID		int=null,
@ShowStock			int = 0,
@UsePromotion  bit = 0,
@UsePreviousNextImages bit = 0,
@DiscountType 	NVARCHAR(1)='P',
@VariationShow 	int = 0,
@TaxInRatio   int=0,
@Expiry			  NVARCHAR(10)=NULL,
@ImageType nvarchar(25)=null,
@ShowAllVaritionPrices bit=0,
@ProductDetailShowOldOrder bit=0,
@GetFilter int=0,
@PriceDecimal int = 2,
@ProductVariationID				INT=0,
@Newvariation				INT=0, /* sona silebilirsin */
@PreSales int=0,
@CustomerDiscount		decimal(18,2)=0,
@CustomerExtraDiscount	decimal(18,2)=0,	
@CustomerIncreaseRate	decimal(18,2)=1,	
@CustomerGroupDiscount	decimal(18,2)=0,	
@NoTax					bit=0,
@CompanyID					Int=0,
@FilterID					int=0,
@DiscountOption			Int=1,
@ShowRelatedVehicle		Int=0,
@PlatformID TINYINT = 0,
@ProductSQLType SMALLINT = 1,
@RegionID SMALLINT=-1,
@ProductType SMALLINT = 0,
@VariationID SMALLINT = 0,
@CustomerDiscount1 DECIMAL(18, 2) = 0,
@CustomerDiscount2 DECIMAL(18, 2) = 0,
@CustomerDiscount3 DECIMAL(18, 2) = 0,
@UserAccountID UNIQUEIDENTIFIER= null,
@CustomerGroupIDs nvarchar(50)=NULL,
/*ParamSQL Parametreler*/
@ParameterCustomer int=0,
@CustomerDiscountID int=0,
@ParameterCustomerGroup int=0,
@ParameterVariant nvarchar(50)=NULL
AS
DECLARE @SQLURUN NVARCHAR(MAX)=''
DECLARE @SQL1 NVARCHAR(MAX)=''
DECLARE @SQL1a NVARCHAR(MAX)=''
DECLARE @SQL2 NVARCHAR(MAX)=''
DECLARE @SQL2a NVARCHAR(MAX)=''
DECLARE @SQL3 NVARCHAR(MAX)=''
DECLARE @SQL3a NVARCHAR(MAX)=''
DECLARE @SQL3b NVARCHAR(MAX)=''
DECLARE @SQL4 NVARCHAR(MAX)=''
DECLARE @SQL4a NVARCHAR(MAX)=''
DECLARE @SQL4b NVARCHAR(MAX)=''
DECLARE @SQL5 NVARCHAR(MAX)=''

DECLARE @Decimal NVARCHAR(1) = '4'

DECLARE @Counter int
DECLARE @value1 as nvarchar(20)
DECLARE @value2 as nvarchar(20)
DECLARE @value3 as nvarchar(20)
DECLARE @value4 as nvarchar(20)
DECLARE @value5 as nvarchar(20)
DECLARE @SqlString as nvarchar(500)=''
DECLARE @StrCounter as nvarchar(500)=''
DECLARE @UpdateViewCount as nvarchar(500)=''

/* GÜVENLİK: dinamik SQL'e eklenen kullanıcı girdileri için güvenli karşılıklar.
   @DBNameQ       : USE ve DB.dbo.Tablo için QUOTENAME'li DB adı. Baş/son boşluk ve dış köşeli parantez
                    orijinaldeki USE davranışıyla aynı sonucu verecek şekilde temizlenir.
   @LanguageCodeS : dil kodunun metin (literal) içinde kullanılacak, tek tırnakları kaçışlanmış hali.
                    Tip VARCHAR bırakıldı; birleştirme sonuçlarının tipi/uzunluk sınırı orijinalle aynı kalır.
   NULL davranışı korunur: girdi NULL ise bunlar da NULL olur ve orijinaldeki gibi dinamik SQL NULL'a döner. */
DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
IF @DBNameBare LIKE N'[[]%]'
	SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare, 2, LEN(@DBNameBare) - 2), N']]', N']')
DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
DECLARE @LanguageCodeS VARCHAR(10) = REPLACE(@LanguageCode, '''', '''''')

/* NOT: ViewCount güncellemesi Trantype'a bakmadan HER çağrıda çalışır (Tran 5000/5001 liste popover'ları,
   Tran 6/7 varyasyon seçimleri dahil). Ürün görüntülenme sayısı gerçekte olduğundan fazla artar. Davranış korunmuştur. */
SET @UpdateViewCount = ' USE '+@DBNameQ+' UPDATE Product SET ViewCount=ViewCount+1 WHERE ProductID='+CAST(@ProductID AS NVARCHAR) ;
exec(@UpdateViewCount)

DECLARE @DiscountOptionString NVARCHAR(200)

/* ÖN YÜKLEME (tüm Trantype'lar): @CustomerID boş GUID değilse müşterinin iskonto oranları, CustomerDiscountID,
   ParameterCustomer / ParameterCustomerGroup, üründe varyasyon olup olmadığı (@ParameterVariant) ve PriceDecimal ayarı okunur.
   NOT: Settings'te PriceDecimal yoksa @PriceDecimal 0 olur (parametre varsayılanı 2 ezilir). Davranış korunmuştur. */
/*ParamSQL BEGIN*/
/*Parametreler gönderildikten sonra silinebilir.*/
Declare @ParamSql as nvarchar(max)
set @ParamSql= 	'USE ' + @DBNameQ + ';
			select @CustomerDiscount=Discount,@CustomerExtraDiscount=ExtraDiscount, @CustomerDiscount1=CustomerDiscount1,@CustomerDiscount2=CustomerDiscount2,@CustomerDiscount3=CustomerDiscount3,@CustomerDiscountID=CustomerDiscountID,@ParameterCustomer=ParameterCustomer,@ParameterCustomerGroup=ParameterCustomerGroup  from customer where Customer.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			/*Çağrı Firmada varyasyon var mı bulmak için*/
			select top 1 @ParameterVariant=isnull(ProductVariationID,0) from productvariation where variationID>0 and  productID= ''' + CAST(@ProductID AS NVARCHAR(50)) + '''
			
			select @PriceDecimal=SettingValue from Settings where settingKey=''PriceDecimal'' 

			'


/* select @SQL1 */

DECLARE @retval1 int,@retval2 int,@retval3 int,@retval4 decimal(18,2),@retval5 decimal(18,2),@retval6 decimal(18,2),@retval7 decimal(18,2),@retval8 decimal(18,2),@retval9 nvarchar(50),@retval10 int

if  CAST(@CustomerID AS NVARCHAR(50)) <>'00000000-0000-0000-0000-000000000000'
Begin
EXEC sp_executesql @ParamSql, 
N'
@ParameterCustomer int  OUTPUT,
@CustomerDiscountID int  OUTPUT,
@ParameterCustomerGroup int  OUTPUT,
@CustomerDiscount decimal(18,2)  OUTPUT,
@CustomerExtraDiscount  decimal(18,2)  OUTPUT,
@CustomerDiscount1  decimal(18,2)  OUTPUT,
@CustomerDiscount2  decimal(18,2)  OUTPUT,
@CustomerDiscount3  decimal(18,2)  OUTPUT, 
@ParameterVariant nvarchar(50)  OUTPUT,
@PriceDecimal int OUTPUT

',
@ParameterCustomer =@retval1 OUTPUT,
@CustomerDiscountID=@retval2 OUTPUT,
@ParameterCustomerGroup=@retval3 OUTPUT,
@CustomerDiscount=@retval4 OUTPUT,
@CustomerExtraDiscount=@retval5 OUTPUT,
@CustomerDiscount1=@retval6 OUTPUT,
@CustomerDiscount2=@retval7 OUTPUT,
@CustomerDiscount3=@retval8 OUTPUT,
@ParameterVariant=@retval9 OUTPUT,
@PriceDecimal=@retval10 OUTPUT;

set @ParameterCustomer =isnull(@retval1,0);
set @CustomerDiscountID=isnull(@retval2,0);
set @ParameterCustomerGroup=isnull(@retval3,0);

set @CustomerDiscount=isnull(@retval4,0)
set @CustomerExtraDiscount=isnull(@retval5,0)
set @CustomerDiscount1=isnull(@retval6,0)
set @CustomerDiscount2=isnull(@retval7,0)
set @CustomerDiscount3=isnull(@retval8,0)

set @ParameterVariant=isnull(@retval9,0)

set @PriceDecimal=isnull(@Retval10,0)

end
/*ParamSQL END*/



/* TRANTYPE 500 - ÜRÜN DETAY SAYFASI: tek seferde şu sonuç kümelerini döner:
   ürün ana satırı (fiyat, 14 iskonto, KDV'li/KDV'siz fiyatlar, stok, marka, SEO alanları), ilgili ürün resimleri,
   ürün resimleri, boş bonus/friendlyurl kümeleri, sepetteki adet (sabit 0), varyasyon anahtarları ve değerleri,
   ürün filtreleri (@FilterID<>0), eski siparişler (@ProductDetailShowOldOrder=1), ön satış adresleri (@PreSales=1),
   lastik uyumlu markalar (b2bartlastik), SEO etiketleri (b2bartlastik) ve destek tipleri.
   @ProductSQLType: 3 = fiyatsız/kurumsal gösterim, 4 = Price tablosundan müşteri grubuna göre fiyat.
   NOT: @ProductSQLType=1 (varsayılan) dalında iç sorgu dış SELECT'in istediği RetailPrice, ActualPrice, Price,
        CurrencyToken gibi kolonları üretmiyor; bu tip 'Invalid column' hatası verir. 1/3/4 dışındaki değerler de aynı.
        Davranış korunmuştur.
   NOT (gereksiz): PRINT 'İşlem Yok' satırları, "IF 1=0" (ürün opsiyonu), "IF(1=1)", "and 1=2" (sepetteki adet) blokları
        etkisizdir; sabit "where 1=0" boş kümeleri ise kolon sırası/küme sayısı bozulmasın diye bırakılmalıdır. */
IF @Trantype=500 /* B2C&B2B Deneme Amaçlı yapıldı YBI */
BEGIN

	/* Y3k Price Ratio indirimlerinde diğer iskontolarda çalışsın istiyor.*/
	Set @DiscountOptionString = ' isnull(Price.PriceValue,0)>0 or isnull(Price.PriceRatio,0)>0 '
	if CAST(@DiscountOption AS NVARCHAR)=1
		if @DBName='b2bY3k'
			set @DiscountOptionString = ' isnull(Price.PriceValue,0)>0 and isnull(Price.PriceRatio,0)=0  '
			else
		set @DiscountOptionString='1<>1' 

	set @CustomerDiscount1=isnull(@CustomerDiscount1,0)
	set @CustomerDiscount2=isnull(@CustomerDiscount2,0)
	set @CustomerDiscount3=isnull(@CustomerDiscount3,0)

	if @PlatformID =0 
			set @PlatformID=1
		/* if @PlatformID&2=2 */
		/* Begin */
		/* Statik Duruma Göre Geçilen Degerler */
		/* set @ProductSQLType=4 */
		/* IF @CustomerID IS NULL */
		/* SELECT @CustomerID = '00000000-0000-0000-0000-000000000000' */

		/* if @DBName='b2bEurobump' or @DBName='b2by3k' or @DBName='b2bartlastik' */
		/* if @DBName='b2bEurobump' or @DBName='b2by3k' */
		/* set @ProductSQLType=3 */

		/* End */
		else if @PlatformID&4=4 and @CompanyID=0 /* sincanlı gibi b2b ve kurumsal */
				Begin
				set @ProductSQLType=3
				set @PlatformID=4 /* demeki kurumsal site */
				End
			else if @PlatformID&1=1 and @CompanyID<>0 /* sincanlı demek login olmuş */
				set @PlatformID=1
			else if @PlatformID&2=2 and @CompanyID<>0 /* sincanlı demek login olmuş */
				set @PlatformID=2
	

/* NOT: Bu IF sadece alttaki "set @ProductSQLType=3" satırını kapsar; girinti yanıltıcıdır, SELECT her durumda çalışır. */
if @ParameterCustomer&4=4 /* demkki fiyatları gizle */
	set @ProductSQLType=3
	SELECT @SQLURUN ='
	USE ' + @DBNameQ + '; 
	DECLARE @CustomerIncreaseRate float=1
	DECLARE @ProductID int
	DECLARE @CustomerDiscount float=0
	DECLARE @NoTax bit=0
	DECLARE @CustomerGroupDiscount float=0
	DECLARE @CustomerGroupID int=0
	DECLARE @TaxInRatio int=' + CAST(@TaxInRatio AS NVARCHAR(2)) + '
	DECLARE @CurrencyID int = '+ISNULL(CAST(@CurrencyID AS NVARCHAR(2)),0)+'
	IF @CurrencyID =-1 
	BEGIN
		SELECT TOP 1 @CurrencyID=CurrencyID FROM [language] where code='''+@LanguageCodeS+'''
	END
	DECLARE @Saleprice float=0
	DECLARE @CurrencyTokenChanged NVARCHAR(3)
	SELECT @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken FROM Currency where CurrencyID=@CurrencyID 
	'
	 IF @NoTax=1 
	 BEGIN
		SET @TaxInRatio=0 
	 END
	/* else if @DBName='b2bsincanli' : without tax olanlarda kdv hariç gelecek, Price lerda hep kdv dail gelecek */
	/* SET @TaxInRatio=1 */


 /*ÜRÜN SEÇİMİ İÇİN SQL HAZIRLAMA İŞLEMLERİ BAŞLANGICI*/
	BEGIN /* ÜRÜN SEÇİMİ İÇİN SQL HAZIRLAMA İŞLEMLERİ */
	SELECT @SQLURUN +=
	' SELECT  
	 TOP 1
	 RetailPrice,
	 ActualPrice,
	 IsPriceDiscount,
	 CurrencyTokenNormal,
	 ProductionDate,
	 ProductVariationID,
	 FixedPriceByVariation,
	 ISNULL(UseMultiPrice,0) as UseMultiPrice,
	 BrandID,
	 	  '
		if @ParameterCustomerGroup=1
			SELECT @SQLURUN +=   ' Null as Name,'
		else
			SELECT @SQLURUN +=   '  Name, '

		SELECT @SQLURUN +=   '
	 BrandLogoUrl,
	 BrandFriendlyUrl,
	 VariationID,
	 ExchangePrice,
	 CurrencyTokenChanged,
	 ProductID,
	 PackageQuantity as PackageQuantity,
	 PackageName,
	 New,
	 ViewCount,
	 FixedPurchaseCount,
	 ProductCode,
	 ImageCode,
	 ProductName,
	 ProductDescription,
	 ProductShortDescription,
	 VideoEmbed,ExplodedView,
	 TaxIn,
	 Model,
	isnull(StockNumber,0) as StockNumber ,
	 HasStock,
	 ImageUrl1,
	 MainProducts,
	 SETitle,
	 CurrencyTokeN,
	 SEDescription,
	 SEKeyword,
	 StockTypeName,
	 ProductOfTheWeek,
	 ProductOfTheDay,
	 ProductOfTheMonth,
	 Sale,
	 ProductHeight,
	 ProductWidth,
	 ProductDepth,
	 DiscountID,
	'

	IF (@ProductSQLType=1) or  (@ProductSQLType=3)
	BEGIN
	SELECT @SQLURUN+=
	'CAST(Price * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100)* ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS Price ,
	'
	END

	IF (@ProductSQLType=4)
	BEGIN
	/* Çağrı Currencysaleprice/iif(@Saleprice=0,1,@Saleprice)* alanını ekledim. Bazı firmalarsa CurrencyID=0 olarak geliyordu. Onlarda etkilenmesindin diye saleprice 1 yaptım. */
	SELECT @SQLURUN+=
	'CAST(IIF(ISNULL(PriceValue,0)=0,Price * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) ,Currencysaleprice/iif(@Saleprice=0,1,@Saleprice)*PriceValue * (IIF(@NoTax = 1, 0, TaxRatio) + 100) / 100)AS DECIMAL(18,2)) As Price, '
	END


	IF @TaxInRatio = 0 or @TaxInRatio = 2
	BEGIN
	SELECT @SQLURUN+='CAST(CAST(RetailPrice AS DECIMAL(18,2)) AS DECIMAL(18,2)) as RetailPriceWithoutTax, '
	
	SELECT @SQLURUN+='CAST(CAST(Price * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS DECIMAL(18,2)) as PriceWithoutTax, '
	SELECT @SQLURUN+=
	'CAST(NormalPrice * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100)* ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS PriceNormal ,'
	SELECT @SQLURUN+='
	CAST(CAST(NormalPrice * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS DECIMAL(18,2)) as PriceNormalWithoutTax, '
	END
	 	ELSE
			BEGIN
			SELECT @SQLURUN+='CAST(CAST(RetailPrice/((IIF(@NoTax=1,0,TaxRatio)+100)/100) AS DECIMAL(18,2)) AS DECIMAL(18,2)) as RetailPriceWithoutTax, '
	
	SELECT @SQLURUN+='CAST(CAST(Price /((IIF(@NoTax=1,0,TaxRatio)+100)/100) * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS DECIMAL(18,2)) as PriceWithoutTax, '
	SELECT @SQLURUN+=
	'CAST(NormalPrice * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100)* ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100)* ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) *(IIF(@NoTax=1,0,TaxRatio)+100)/100 AS DECIMAL(18,2)) AS PriceNormal ,'
	SELECT @SQLURUN+='
	CAST(CAST(NormalPrice /((IIF(@NoTax=1,0,TaxRatio)+100)/100) * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) AS DECIMAL(18,2)) AS DECIMAL(18,2)) as PriceNormalWithoutTax, '
	END
	
	
	
	
		IF (@ProductSQLType=3)
		BEGIN
		SELECT @SQLURUN +='
		FreeShipping,GetProposal,Shipment, isNull(CriticStockNumber,0) as CriticStockNumber,Brand , TaxRatio,ProductShortCode,OEM,ManufacturerPartNumber,ISNULL(Discount1,0) as Discount1, ISNULL(Discount2,0) as Discount2, ISNULL(Discount3,0) as Discount3, ISNULL(Discount4,0) as Discount4, ISNULL(Discount5,0) as Discount5,ISNULL(Discount6,0) as Discount6,ISNULL(Discount7,0) as Discount7,ISNULL(Discount8,0) as Discount8,ISNULL(Discount9,0) as Discount9,ISNULL(Discount10,0) as Discount10,ISNULL(Discount11,0) as Discount11,ISNULL(Discount12,0) as Discount12,ISNULL(Discount13,0) as Discount13,ISNULL(Discount14,0) as Discount14,ISNULL(Expiry,0) as Expiry 
		,ISNULL(rotate360,0) as rotate360 , ISNULL(flipper,0) as flipper,Purchasable,ISNULL(VariationDesignType,-1) as VariationDesignType,VariationKeyCount as VariationKeyCount,ISNULL(TotalRank,0) as TotalRank,ISNULL(CommentCount,0) as CommentCount,Field1,Field2,Field3,Field4,Field5,Field6,ISNULL(ProductOptionID,0) as ProductOptionID,Consumption,Lubricity,NoiseLevel,
		Icon1,Icon2,Icon3,Icon4,Icon5,Icon6,Icon7,Icon8,VehicleTypeID,Season,ProductWeight,ProductVolume
		FROM 
		('
		END
		ELSE
		BEGIN
		SELECT @SQLURUN +='
		FreeShipping,GetProposal,Shipment,CriticStockNumber,Brand , TaxRatio,ProductShortCode,OEM,ManufacturerPartNumber,ISNULL(Discount1,0) as Discount1, ISNULL(Discount2,0) as Discount2, ISNULL(Discount3,0) as Discount3, ISNULL(Discount4,0) as Discount4, ISNULL(Discount5,0) as Discount5,ISNULL(Discount6,0) as Discount6,ISNULL(Discount7,0) as Discount7,ISNULL(Discount8,0) as Discount8,ISNULL(Discount9,0) as Discount9,ISNULL(Discount10,0) as Discount10,ISNULL(Discount11,0) as Discount11,ISNULL(Discount12,0) as Discount12,ISNULL(Discount13,0) as Discount13,ISNULL(Discount14,0) as Discount14,ISNULL(Expiry,0) as Expiry 
		,ISNULL(rotate360,0) as rotate360 , ISNULL(flipper,0) as flipper,Purchasable,ISNULL(VariationDesignType,-1) as VariationDesignType,VariationKeyCount as VariationKeyCount,ISNULL(TotalRank,0) as TotalRank,ISNULL(CommentCount,0) as CommentCount,Field1,Field2,Field3,Field4,Field5,Field6,ISNULL(ProductOptionID,0) as ProductOptionID,Consumption,Lubricity,NoiseLevel,
		Icon1,Icon2,Icon3,Icon4,Icon5,Icon6,Icon7,Icon8,VehicleTypeID,Season,ProductWeight,ProductVolume
		
		FROM 
		('
		END
	
		
						SELECT @SQLURUN +='
							SELECT DISTINCT
							Product.TaxRatio,
							Product.ProductID as ProductVariationID,
							product.FixedPriceByVariation,
							Brand.BrandID,
							Brand.Name,
							 Product.ProductionDate,
							Brand.Logo AS BrandLogoUrl,'

							BEGIN /* URUN SEÇİMİ FİELD LARI SORGU TİPİNE GÖRE BELİRLENİYOR.. */
						
								IF (@ProductSQLType=3) /* STANDART DURUM */
								BEGIN

								

										SELECT @SQLURUN +=' Currency.CurrencyToken,Currency.CurrencyToken AS CurrencyTokenNormal,'
										SELECT @SQLURUN +='0 as FixedPurchaseCount,'
										SELECT @SQLURUN +='0 as PackageName,'
										SELECT @SQLURUN +='0 AS BrandFriendlyUrl,'
										SELECT @SQLURUN +='0 AS VariationID,'
										SELECT @SQLURUN +='0 AS NormalPrice,'
									    SELECT @SQLURUN +=' @Saleprice as ExchangePrice,Currency.CurrencyToken  as CurrencyTokenChanged,'		
	 									SELECT @SQLURUN +=' 0 AS ActualPrice ,'
										SELECT @SQLURUN +=' 0 as Price,'
											IF @TaxInRatio = 0 or @TaxInRatio = 2
													SELECT @SQLURUN +=' CAST(ISNULL(Product.RetailPrice,0) AS DECIMAL(18,2)) as RetailPrice,'
											ELSE
											SELECT @SQLURUN +=' CAST(ISNULL(Product.RetailPrice,0)*(Product.TaxRatio+100)/100 AS DECIMAL(18,2)) as RetailPrice,'

  									  /* Y3k kurumsal web sitedinde kullanıyor. */
										 SELECT @SQLURUN +=' 0 as IsPriceDiscount,'
										  SELECT @SQLURUN +=' 0 as UseMultiPrice,'
										    SELECT @SQLURUN +=' 0 as Discount5,'
									
								END
								IF (@ProductSQLType=4) /* STANDART DURUM */
								/* Çağrı CISNULL(iif(@CurrencyID=0,1,Currency.SalePrice), 1) AS CurrencySalePrice, alanını ekledim. Detail sayfasında eğer sabit fiyat girildiyse sabit fiyatın kurla çarpımı göstermiyor. Bazı firmalarda CurrencyID=0 geliyordu. Onlarda etkilenmemsi için iff koydum. */
								BEGIN
										SELECT @SQLURUN +='
											iif (ISNULL(Price.PriceValue,0)=0 or not GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2033''),0,Price.PriceValue) as  PriceValue,
										Price.PriceID,
										Price.CustomerGroupID,
										Currency.CurrencyToken,
										Currency.CurrencyToken AS CurrencyTokenNormal,
										ISNULL(iif(@CurrencyID=0,1,Currency.SalePrice), 1) AS CurrencySalePrice,
										ISNULL(PackageLanguagePrice.PackageName,PackageLanguage.PackageName) as PackageName,
										IIF(ISNULL(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,
										IIF(Product.FixedPurchaseCount=0,1,IIF(Product.FixedPurchaseCount=0,1,ISNULL(Product.FixedPurchaseCount,1)))) as FixedPurchaseCount,
										'
										SELECT @SQLURUN +='
											(SELECT TOP 1 UrlRewriteLanguage.FriendlyUrl FROM UrlRewrite INNER JOIN UrlRewriteLanguage on UrlRewrite.UrlRewriteID=UrlRewriteLanguage.UrlRewriteID AND UrlRewrite.CmsPageID=15 AND UrlRewrite.ParameterID=Brand.BrandID where UrlRewriteLanguage.LanguageCode='''+@LanguageCodeS+''') as BrandFriendlyUrl,
											ISNULL(Product.VariationID,0) as VariationID,
											
											'

										
						IF @CurrencyID <> 0
						SELECT @SQLURUN += ' @Saleprice as ExchangePrice,@CurrencyTokenChanged as CurrencyTokenChanged, '
						Else
						SELECT @SQLURUN += ' Currency.SalePrice as ExchangePrice,Currency.CurrencyToken as CurrencyTokenChanged, '
					
						

						/*PriceNormal BEGIN*/
						SELECT @SQLURUN += ' CAST(ISNULL(Price.Price,ISNULL(Price.Price,0))*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10)) 
						IF @TaxInRatio = 1	or @TaxInRatio = 2 SELECT @SQLURUN +='*(Product.TaxRatio+100)/100' 
						SELECT @SQLURUN += ' AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS NormalPrice,'
						/*PriceNormal END*/

						/*ActualPrice BEGIN*/
						SELECT @SQLURUN += ' CAST(' 
						IF @CurrencyID <> 0 SELECT @SQLURUN +=' Currency.SalePrice /@Saleprice *'
						SELECT @SQLURUN +=' ISNULL(Price.Price,ISNULL(Price.Price,0))*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))
						IF @TaxInRatio = 1	or @TaxInRatio = 2 SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
						SELECT @SQLURUN +='  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))  AS ActualPrice, '
						/*ActualPrice END*/

						/*Price BEGIN*/
						SELECT @SQLURUN += ' CAST('
						IF @CurrencyID <> 0 SELECT @SQLURUN += ' Currency.saleprice /@Saleprice *'
						SELECT @SQLURUN += ' iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033''),Price.PriceValue,Price.Price)
						*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10)) 
						IF @TaxInRatio = 1 or @TaxInRatio = 2	SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
						SELECT @SQLURUN +='   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as Price, '
						/*Price END*/

						/*RetailPrice BEGIN*/
						SELECT @SQLURUN += ' CAST((ISNULL(Price.RetailPrice,0)'
						IF @TaxInRatio = 1 SELECT @SQLURUN += '*(Product.TaxRatio+100)/100 '
						SELECT @SQLURUN += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPrice,'
						/*RetailPrice END*/


										SELECT @SQLURUN +=
										'CASE
			 								WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND  ISNULL(Price.PriceEndDate, ''01.01.2033'') or Product.Sale=1 THEN
											IIF (Price.PriceValue<>0 or Price.PriceRatio<>0 or Product.Sale=1  and  GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2133'') ,1,IIF (Product.PriceValue<>0 or Product.PriceRatio<>0 or Product.Sale=1 ,1,0)) 
											ELSE
	 										0 
											END
											AS IsPriceDiscount,
											ISNULL(Price.MultiPrice,0) as UseMultiPrice,
											'
								END

							END

							SELECT @SQLURUN+='
							Product.ProductID,
							ISNULL(product.PackageQuantity,1) as PackageQuantity,
							Product.New, 
							Product.ViewCount,
							Product.ProductCode,
							Product.ImageCode,
							ProductLanguage.ProductName,
							ProductLanguage.ProductDescription,
							ProductLanguage.ProductShortDescription,
							ProductLanguage.VideoEmbed,
							ProductLanguage.ExplodedView,
							Product.TaxIn,
							Product.Model,
							'
							/*İşlem Yapıldı*/
							SELECT @SQLURUN+= 'Product.StockNumber-ISNULL(tbl.CartQuantity,0) as StockNumber,ISNULL(Product.HasStock,''False'') as HasStock,'
							/* SELECT @SQLURUN+= 'Product.StockNumber-ISNULL(0,0) as StockNumber,ISNULL(Product.HasStock,''False'') as HasStock,' */

							SELECT @SQLURUN+='
							Product.ImageUrl AS ImageUrl1,
							isnull(Product.MainProducts,0) as MainProducts,
							ProductLanguage.SETitle,
							ProductLanguage.SEDescription,
							ProductLanguage.SEKeywords AS SEKeyword,
							StockTypeLanguage.Name AS StockTypeName,
							ProductOfTheWeek,
							ProductOfTheDay,
							ProductHeight,
							ProductWidth,
							ProductDepth, 
							ProductOfTheMonth,
							Sale,
							FreeShipping,
							GetProposal,
							Shipment,
							CriticStockNumber,
							Brand.Name as Brand,
							ProductShortCode,
							OEM,	 
							Product.ManufacturerPartNumber,
							Product.rotate360,
							Product.flipper,
							Product.Purchasable,
							ISNULL(Product.VariationDesignType,-1) as VariationDesignType ,
							ISNULL(Product.TotalRank,0) as TotalRank,
							ISNULL(Product.CommentCount,0) as CommentCount,
							Product.VariationKeyCount,
							Product.Field1,
							Product.Field2,
							Product.Field3,
							Product.Field4,
							Product.Field5,
							Product.Field6,
							Product.ProductOptionID,
							'

							/*İndirim Hesaplamalrı*/
							
								IF (@ProductSQLType=1)
								BEGIN

								if CAST(@CustomerDiscountID AS NVARCHAR)=0
						SELECT @SQLURUN += '
								0 as DiscountID,
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6, '
								else
						SELECT @SQLURUN += '
								 isnull(DiscountID,0) as DiscountID,
								isnull(Discount.Discount1,0) as Discount1, isnull(Discount.Discount2,0) as Discount2,isnull(Discount.Discount3,0) as Discount3,isnull(Discount.Discount4,0) as Discount4,isnull(Discount.Discount5,0) as Discount5,isnull(Discount.Discount6,0) as Discount6, '



								SELECT @SQLURUN+='
								' + cast(@CustomerDiscount AS NVARCHAR(10)) + ' as Discount12
								 ,
								 case	
								WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate,''01.01.2033'') THEN
								isnull(Price.PriceRatio,0)
							 ELSE
	 							0
								end AS Discount13
								,' + cast(@CustomerGroupDiscount AS NVARCHAR(10)) + ' as Discount14
								,' + cast(@CustomerExtraDiscount AS NVARCHAR(10)) + ' as Discount7
								,' + cast(@CustomerDiscount1 AS NVARCHAR(10)) + ' as Discount8
								,' + cast(@CustomerDiscount2 AS NVARCHAR(10)) + ' as Discount9
								,' + cast(@CustomerDiscount3 AS NVARCHAR(10)) + ' as Discount10
								,isnull(CompanyBrand.BrandDiscount1,0) as Discount11,
														'
								END
								
								IF (@ProductSQLType=3)
								BEGIN
								SELECT @SQLURUN+='
															0 as DiscountID,
															0 as Discount1,
															0 as Discount2,
															0 as Discount3,
															0 as Discount4,
															0 as Discount6,
															0 as Discount7,
															0 as Discount8,
															0 as Discount9,
															0 as Discount10,
															0 as Discount11,
															0 as Discount12,
															0 as Discount13,
															0 as Discount14,
														'
								END

								IF (@ProductSQLType=4)
								BEGIN

						if CAST(@CustomerDiscountID AS NVARCHAR)=0
						SELECT @SQLURUN += '
								0 as DiscountID,
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6, '
								else
						SELECT @SQLURUN += '
								 isnull(DiscountID,0) as DiscountID,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount1,0)) AS Discount1,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount2,0)) AS Discount2,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount3,0)) AS Discount3,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount4,0)) AS Discount4,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount5,0)) AS Discount5,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount6,0)) AS Discount6, '

								SELECT @SQLURUN += '
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount AS NVARCHAR(10)) + ') AS Discount7,
										CASE	
											WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
											isnull(Price.PriceRatio,0)
											ELSE
		 									0
											end AS Discount13,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerGroupDiscount AS NVARCHAR(10)) + ') AS Discount14,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerExtraDiscount AS NVARCHAR(10)) + ') AS Discount12,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount1 AS NVARCHAR(10)) + ') AS Discount8,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount2 AS NVARCHAR(10)) + ') AS Discount9,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount3 AS NVARCHAR(10)) + ') AS Discount10,
									IIF(' + @DiscountOptionString + ',0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11,
								
								'
								END
							
							
							SELECT @SQLURUN+='
							Null as Expiry,
							Consumption,
							Lubricity,
							NoiseLevel,
							Icon1,
							Icon2,
							Icon3,
							Icon4,
							Icon5,
							Icon6,
							Icon7,
							Icon8,
							VehicleTypeID,
							Season,
							ProductWeight,
							ProductVolume
							FROM'
							
							
							/*Sorgu Türüne Göre İlişkiler Belirleniyor.*/
							/*1 VE 3 olma durumu*/
							IF (@ProductSQLType=1)
							BEGIN
							SELECT @SQLURUN+=' Product WITH (NOLOCK) 
							INNER JOIN ProductLanguage ON Product.ProductID = ProductLanguage.ProductID 
							LEFT JOIN Brand ON Product.BrandID = Brand.BrandID 
							LEFT OUTER JOIN StockType ON Product.StockTypeID = StockType.ID 
							INNER JOIN StockTypeLanguage ON StockTypeLanguage.StockTypeID = StockType.ID AND StockTypeLanguage.LanguageCode = '''+@LanguageCodeS+''' 
						
							'
							SELECT @SQLURUN+=' INNER JOIN Price ON Product.ProductID = Price.ProductID'

							SELECT @SQLURUN+='
							LEFT JOIN PackageLanguage on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
			  				LEFT JOIN PackageLanguage as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+'''
							'
							/*İşlem Yapıldı*/

							SELECT @SQLURUN+='Left join (SELECT CartDetail.Quantity as CartQuantity,ProductID from CartDetail where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
							) as tbl on Product.ProductID = tbl.ProductID '


							 SELECT @SQLURUN+='INNER JOIN Currency WITH (NOLOCK) ON Currency.CurrencyID = iif(Price.CurrencyID>0,Price.CurrencyID,Product.CurrencyID)'

							 if CAST(@CustomerDiscountID AS NVARCHAR)<>0
	SELECT @SQLURUN+= '  
	LEFT JOIN
                         Discount ON ISNULL(Product.ProductDiscountID, 0) = ISNULL(Discount.ProductDiscountID, 0) and Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)


							 END

						

							IF (@ProductSQLType=3)
							BEGIN
							SELECT @SQLURUN+=' Product WITH (NOLOCK) 
							INNER JOIN ProductLanguage ON Product.ProductID = ProductLanguage.ProductID 
							LEFT JOIN Brand ON Product.BrandID = Brand.BrandID 
							LEFT OUTER JOIN StockType ON Product.StockTypeID = StockType.ID 
							INNER JOIN StockTypeLanguage ON StockTypeLanguage.StockTypeID = StockType.ID AND StockTypeLanguage.LanguageCode = '''+@LanguageCodeS+''' 
							'
							SELECT @SQLURUN+=' LEFT JOIN Currency WITH (NOLOCK) ON Currency.CurrencyID = Product.CurrencyID '
							
							SELECT @SQLURUN+='LEFT JOIN PackageLanguage on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+''''
							
							SELECT @SQLURUN+='Left join (SELECT CartDetail.Quantity as CartQuantity,ProductID from CartDetail where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
							) as tbl on Product.ProductID = tbl.ProductID '

  						  
						  		 if CAST(@CustomerDiscountID AS NVARCHAR)<>0
	SELECT @SQLURUN+= '  
	LEFT JOIN
                         Discount ON ISNULL(Product.ProductDiscountID, 0) = ISNULL(Discount.ProductDiscountID, 0) and Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)

						  END


						IF (@ProductSQLType=4)
							BEGIN
							SELECT @SQLURUN+=' Product WITH (NOLOCK) 
							INNER JOIN ProductLanguage ON Product.ProductID = ProductLanguage.ProductID 
							LEFT JOIN Brand ON Product.BrandID = Brand.BrandID 
							LEFT OUTER JOIN StockType ON Product.StockTypeID = StockType.ID 
							INNER JOIN StockTypeLanguage ON StockTypeLanguage.StockTypeID = StockType.ID AND StockTypeLanguage.LanguageCode = '''+@LanguageCodeS+''' 
						
							'

							/* Burada */
							SELECT @SQLURUN += '  INNER JOIN Price WITH (NOLOCK) ON Price.ProductID = Product.ProductID  and Price.Main=1
								AND 
								 ISNULL(
								 IIF(
									   EXISTS 
									   (
							   			 SELECT PriceID FROM 
										 Price AS PRC WHERE PRC.ProductID=Price.ProductID 
								
										 AND  
										 ISNULL(Price.CustomerGroupID,1)='+CAST(ISNULL(@CustomerGroupID,0) as NVARCHAR(25))+'
									   ),
									   1,
									   IIF(ISNULL(Price.CustomerGroupID,1)=1  AND (ISNULL(Price.RegionID,1)='+CAST(ISNULL(@RegionID,1) as NVARCHAR(25))+'),1,0)
								 ),0)=1'

							SELECT @SQLURUN+='
							LEFT JOIN PackageLanguage on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
			  				LEFT JOIN PackageLanguage as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+'''
							'
							/*İşlem Yapıldı*/

							SELECT @SQLURUN+='Left join (SELECT CartDetail.Quantity as CartQuantity,ProductID from CartDetail where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
							) as tbl on Product.ProductID = tbl.ProductID '


							 SELECT @SQLURUN+='INNER JOIN Currency WITH (NOLOCK) ON Currency.CurrencyID = iif(Price.CurrencyID>0,Price.CurrencyID,Product.CurrencyID)'
							 		 if CAST(@CustomerDiscountID AS NVARCHAR)<>0
	SELECT @SQLURUN+= '  
	LEFT JOIN
                         Discount ON ISNULL(Product.ProductDiscountID, 0) = ISNULL(Discount.ProductDiscountID, 0) and Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)

							 END

							

							 IF (isnull(@Expiry,0)<>0) SELECT @SQLURUN+=' AND Discount.Expiry='+CAST(@Expiry AS NVARCHAR)+' '
							
							 	
								  SELECT @SQLURUN+=' LEFT JOIN CompanyBrand ON Brand.BrandID = CompanyBrand.BrandID '
							  if CAST(ISNULL(@CompanyID,0) as NVARCHAR(25))<>'0'
                                     SELECT @SQLURUN+='    AND CompanyBrand.CompanyID = '+CAST(ISNULL(@CompanyID,0) as NVARCHAR(25))

							SELECT @SQLURUN+=' WHERE   
							
							 Product.Deleted=0 AND Product.Active=1 AND Product.ProductID='+CAST(@ProductID AS NVARCHAR)+'  AND (CompanyBrand.PlatformID is null or   not CompanyBrand.PlatformID & ' + CAST(@PlatformID AS NVARCHAR(2)) + '=' + CAST(@PlatformID AS NVARCHAR(2))  +')'

							 if CAST(@PlatformID AS NVARCHAR(2))<>0
							 SELECT @SQLURUN+=' 
							and  (isnull(Product.PlatformID,0)=0 or not( Product.PlatformID & ' + CAST(@PlatformID AS NVARCHAR(2)) + ' =' + CAST(@PlatformID AS NVARCHAR(2)) + ')) 
							 '


							/* Sorgu türüne göre koşul şartları kontrol ediliyor. */
							IF (@ProductSQLType=1)
							BEGIN
								SELECT @SQLURUN+=' AND Price.CustomerGroupID='+CAST(@CustomerGroupID AS NVARCHAR)+' '
							END
						

							IF (@ProductSQLType=3)
							BEGIN
								PRINT 'İşlem Yok'
							END
							
							IF (@ProductSQLType=4)
							BEGIN
								/* SELECT @SQLURUN+=' AND Price.CustomerGroupID='+CAST(@CustomerGroupID AS NVARCHAR)+' ' */
								PRINT 'İşlem Yok'
							END
							/* Koşul Şartları Kontrolü Bitti*/
							SELECT @SQLURUN+=' AND ProductLanguage.LanguageCode='''+@LanguageCodeS+''' ) as tbl
					'
					IF (@ProductSQLType=3)
							BEGIN
								PRINT 'İşlem Yok'
							END
							ELSE
							BEGIN
							SELECT @SQLURUN+='
								ORDER BY CustomerGroupID DESC
							'
							END
			END

	/*ÜRÜN SEÇİMİ İÇİN SQL HAZIRLAMA İŞLEMLERİ BİTİŞİ*/

	SELECT @SQL2=
		' SELECT ISNULL(FileType,1) as FileType ,ProductImages.ProductID,ProductImages.ImageUrl,StoreWideThumbnail,ProductPageImage,ProductZoomImage,ProductImages.ImageDescription FROM '+@DBNameQ+'.dbo.ProductRelated
		INNER JOIN '+@DBNameQ+'.dbo.ProductImages ON '+@DBNameQ+'.dbo.ProductRelated.RelatedProductID='+@DBNameQ+'.dbo.ProductImages.ProductID
		WHERE '+@DBNameQ+'.dbo.ProductRelated.ProductID='+ CAST(@ProductID AS NVARCHAR) 
		SELECT @SQL2+=
		'
		 SELECT DISTINCT ISNULL(FileType,
	       1) AS FileType,
	     ProductImages.ImageUrl,
		 ProductImages.ImageUrl as  StoreWideThumbnail,
	      iif(not ProductImages.ImageUrl is null,replace(ProductImages.ImageUrl,''StoreWideThumbnail'',''ProductPageImage''),ProductPageImage) as ProductPageImage,
	      iif(not ProductImages.ImageUrl is null,replace(ProductImages.ImageUrl,''StoreWideThumbnail'',''ProductZoomImage''),ProductZoomImage) as ProductZoomImage,
	     isnull(ProductImages.SortNo,10000) as SortNo,
	     ISNULL(ProductImages.VariationValueID,
	       0) AS VariationValueID,
	     ProductImages.ImageDescription,
					 VariationValueLanguage.Name as VariationValueName 
	 FROM ProductImages 
	 LEFT JOIN VariationValue ON ProductImages.VariationValueID = VariationValue.VariationValueID
	 LEFT JOIN VariationValueLanguage ON VariationValue.VariationValueID = VariationValueLanguage.VariationValueID
	 AND VariationValueLanguage.LanguageCode = '''+@LanguageCodeS+'''
	 WHERE ProductID='+ CAST(@ProductID AS NVARCHAR) +' 
	 AND ProductImages.UseInProductDetail=1
	 AND ProductImages.Active=1
	ORDER BY VariationValueID,SortNo asc'
		/* ilgili ürün resimler */
		/* SELECT @SQL2+=' UPDATE '+@DBName+'.dbo.Product SET ViewCount=ViewCount+1 WHERE ProductID='+CAST(@ProductID AS NVARCHAR) */
			
	
		
		
		SELECT @SQL2+='
		select Null as BonusDuration, null as BonusAmount where 1=0
	 '
		/* SELECT TOP 1 */
		/* CASE ISNULL(BonusType.Duration,0) */
		/* when 0 then NULLIF ( ''1900-01-01 00:00:00.000'' , ''1900-01-01 00:00:00.000'' ) */
		/* ELSE DATEADD(DAY,Duration,GETDATE()) */
		/* END as BonusDuration */
		/* ,ISNULL(BonusAmount,0) as BonusAmount FROM '+@DBName+'.dbo.BonusType WHERE active=1 AND BonusTypeId=7 */
		
		SELECT @SQL2a =''
	
	BEGIN
	SELECT @SQL2a+=' 	SELECT Null as FriENDlyUrl,Null as ImageUrl,Null as ProductID where 1=0 '
	SELECT @SQL2a+=' SELECT Null as FriENDlyUrl,Null as ImageUrl,Null as ProductID where 1=0 '
	END 
	 	
			if @UsePromotion = 1 and @PreSales<>1
		SELECT @SQL2a+=' select null ' /* promosyonla ilgil bölüm vardı kaldırdım*/


	 IF not (@CustomerID IS NULL) 	and 1=2
			SELECT @SQL2a +='SELECT sum(quantity) as CurrentProductQuantityInCart
			FROM '+@DBNameQ+'.dbo.cartdetail where customerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			and ProductID= '+CAST(@ProductID as nvarchar(10))+' AND (ExpiryDate>=GETDATE() or IsItCartPromotion=0)'
		ELSE
			SELECT @SQL2a +='SELECT 0 as CurrentProductQuantityInCart'
		
		/*  */
	
		/* ürün varyasyon */
	
	
	
	SELECT @SQL3 =' Use ' + @DBNameQ 
	IF @VariationShow<>0 and @VariationID<>0
	BEGIN
	SELECT @SQL3 +='
	SELECT distinct Product.ProductID,ISNULL(VariationKey.SortNo,1) as SortNo, VariationKeyLanguage.Name AS VariationKeyName, VariationKey.VariationKeyID, ISNULL(VariationKey.DesignType, 0) AS DesignType, VariationLanguage.VariationName as VariationName,VariationLanguage.VariationLabel1,VariationLanguage.VariationLabel2
	FROM   Product INNER JOIN VariationKey ON Product.VariationID = VariationKey.VariationID INNER JOIN VariationKeyLanguage ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID 
	 inner join VariationLanguage on VariationLanguage.VariationID = VariationKey.VariationID 
	  '
	
	
	
	SELECT @SQL3 +='
	WHERE  (VariationKeyLanguage.LanguageCode = '''+@LanguageCodeS+''') AND (VariationKey.Active = 1) AND (VariationKey.Deleted = 0) AND Product.ProductID='+CAST(@ProductID AS NVARCHAR) + '
	
	DECLARE @VariationShow INT
	'
		
		/*
		VariationShow
	
		<option value="1">Tablolu Gösterim</option>
		<option value="2">Radio Gösterim</option>
		<option value="3">Combo Box</option>
		@VariationShow null ise üründeki gösterim tipini al
		*/
	IF @VariationShow=0
	SELECT @SQL3 +=' 
		SET @VariationShow= (SELECT ISNULL(VariationDesignType,3) FROM Product Where ProductID='+CAST(@ProductID AS NVARCHAR)+')'
		ELSE
	SELECT @SQL3 +='SET @VariationShow= '''+cast(@VariationShow as nvarchar)+''''
	
	/* Combo Box , Önemli not Radio butonda product varyasyon ProductVariationID arıyor o yüzden ikinci bölüme gidiyor*/
	SELECT @SQL3 +='
	IF @VariationShow=3 
	
	
	 SELECT distinct VariationValue1.SortNo,VariationValue1.VariationKeyID,VariationValue1.VariationValueID,VariationValueLanguage1.Name as VariationValueName,ProductVariation.ProductID,VariationValue1.ImageUrl, VariationValue1.Color,
	CASE
	when ProductVariation.VariationValueID2 is null then ISNULL(ProductVariation.stockNumber,0)-ISNULL(ProductVariation.StockNumberBuffer,0)-ISNULL(tbl.CartQuantity,0) 
	ELSE null
	END as StockNumber,Price.Price,Price.PriceID,currency.CurrencyToken
	
	FROM  ProductVariation INNER JOIN
			Product as TempTbl ON TempTbl.ProductID = ProductVariation.ProductID 
				 LEFT JOIN   VariationValue as VariationValue1 on VariationValue1.VariationValueID = ProductVariation.VariationValueID1 INNER JOIN
	       VariationValueLanguage as VariationValueLanguage1 ON VariationValue1.VariationValueID = VariationValueLanguage1 .VariationValueID AND VariationValueLanguage1.LanguageCode ='''+@LanguageCodeS+'''
			 
	
							 	 LEFT JOIN (SELECT CartDetail.Quantity as CartQuantity,ProductVariationID FROM CartDetail where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
	      ) AS TBL on ProductVariation.ProductVariationID = tbl.ProductVariationID
		  /*Çağrı Varyasyon tablosunda fiyat da dönmesi için*/
		  left Join Price on price.ProductID=ProductVariation.ProductID and  ProductVariation.ProductVariationID=Price.ProductVariationID
		  left join currency on Price.CurrencyID=Currency.CurrencyID
							WHERE (ProductVariation.Active = 1) AND TempTbl.ProductID='+CAST(@ProductID AS NVARCHAR)+ '
	
	
	
	 ELSE
	
	SELECT VariationValue1.VariationValueID as VariationValueID1,VariationValue2.VariationValueID as VariationValueID2,VariationValueLanguage1.Name as VariationValue1,VariationValueLanguage2.Name as VariationValue2,ProductVariation.ProductVariationID,ProductVariation.ProductID,ISNULL(ProductVariation.stockNumber,0)-ISNULL(ProductVariation.StockNumberBuffer,0)-ISNULL(tbl.CartQuantity,0) as StockNumber,VariationValue1.SortNo as SortNo1 ,VariationValue2.SortNo as SortNo2,Price.Price,Price.PriceID,Currency.CurrencyToken
	
			FROM  ProductVariation INNER JOIN
			 Product ON Product.ProductID = ProductVariation.ProductID AND Product.ProductID='+CAST(@ProductID AS NVARCHAR)+ '
				 LEFT JOIN   VariationValue as VariationValue1 on VariationValue1.VariationValueID = ProductVariation.VariationValueID1 INNER JOIN
	       VariationValueLanguage as VariationValueLanguage1 ON VariationValue1.VariationValueID = VariationValueLanguage1 .VariationValueID AND VariationValueLanguage1.LanguageCode ='''+@LanguageCodeS+'''
			 	 LEFT JOIN   VariationValue as VariationValue2 on VariationValue2.VariationValueID = ProductVariation.VariationValueID2 LEFT JOIN
	       VariationValueLanguage as VariationValueLanguage2 ON VariationValue2.VariationValueID = VariationValueLanguage2 .VariationValueID AND VariationValueLanguage2.LanguageCode ='''+@LanguageCodeS+'''
	
							 	 LEFT JOIN (SELECT CartDetail.Quantity as CartQuantity,ProductVariationID FROM CartDetail where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
	      ) AS TBL on ProductVariation.ProductVariationID = tbl.ProductVariationID
		   /*Çağrı Varyasyon tablosunda fiyat da dönmesi için*/
		  left Join Price on price.ProductID=ProductVariation.ProductID and  ProductVariation.ProductVariationID=Price.ProductVariationID
		   left join currency on Price.CurrencyID=Currency.CurrencyID
							WHERE
							(Product.Active = 1) AND (ProductVariation.Active = 1) AND (Product.Deleted = 0) AND Product.ProductID='+CAST(@ProductID AS NVARCHAR) + ' 
							Order by VariationValue1,SortNo2
		'
		
	
	
	
	
	END
		ELSE
		SELECT @SQL3+=' SELECT null
		SELECT null
		 '
	
		SELECT @SQL4=''
		IF 1=0 /* bunu gösteri market için yapmıştık şu anda kimse kullanmıyor pasIFe aldım */
		/* -product option */
		SELECT @SQL4+=' SELECT DISTINCT vk.VariationKeyID,ISNULL(ProductOption.Price,0) as Price, vkl.Name as VariationKeyName, vv.VariationValueID, vvl.Name as VariationValueName, ROW_NUMBER() over(order by vk.VariationKeyID,vvl.VariationValueID) as Row
		FROM VariationKey vk 
		LEFT JOIN VariationKeyLanguage vkl on vk.VariationKeyID = vkl.VariationKeyID
		inner join VariationValue vv on vv.VariationKeyID = vkl.VariationKeyID AND vv.Deleted=0 AND vv.Active=1
		
		LEFT JOIN ProductOption on ProductOption.VariationValueID = vv.VariationValueID AND ProductOption.ProductID='+Cast(@ProductID as nvarchar)+'
		inner join Product on Product.ProductID=ProductOption.ProductID
		LEFT JOIN VariationValueLanguage vvl on vvl.VariationValueID = vv.VariationValueID
		where vk.Active=1 AND vk.Deleted=0 AND vkl.LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+''' AND vvl.LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+'''
		and vk.VariationID = Product.ProductOptionID ORDER BY VariationKeyID, VariationValueID desc;'
		ELSE
		SELECT @SQL4+=' SELECT null '
	 IF(1=1)
		BEGIN
		/* Bu örnek ten baktım http://stackoverflow.com/questions/12435284/comma-separated-values-in-one-column-sql-server */
	/* Normal çalışan hali */
	/* SELECT  FilterValue.FilterKeyID as ID, FilterValueLanguage.Name as FilterKeyName, FilterKeyLanguage.Name AS FilterValueName */
	/* FROM   FilterValueLanguage INNER JOIN */
	/* FilterValue ON FilterValueLanguage.FilterValueID = FilterValue.FilterValueID INNER JOIN */
	/* ProductFilter ON FilterValue.FilterValueID = ProductFilter.FilterValueID INNER JOIN */
	/* FilterKeyLanguage ON FilterValue.FilterKeyID = FilterKeyLanguage.FilterKeyID */
	/* WHERE  FilterValue.active=1 AND FilterValue.deleted=0 AND (ProductFilter.ProductID = 26) AND (FilterValueLanguage.LanguageCode = N'''+@LanguageCode+''') */
	
	
	 
 IF(@FilterID<>0)
	SELECT @SQL4+='	
	SELECT
	ID,FilterKeyName,left(ListOfOrders,len(ListOfOrders)-1) as FilterValueName,FilterSortNo FROM
	(
	SELECT FilterSortNo,ID,FilterKeyName,
	(SELECT FilterValueName+'','' FROM 
	(
	SELECT DISTINCT FilterValueLanguage.Name AS FilterValueName, FilterValue.FilterKeyID, FilterValue.FilterValueID
	FROM   FilterValue INNER JOIN
	       FilterValueLanguage ON FilterValueLanguage.FilterValueID = FilterValue.FilterValueID INNER JOIN
	       ProductFilter ON ProductFilter.FilterValueID = FilterValue.FilterValueID
	WHERE  FilterValue.active=1 AND FilterValue.deleted=0 AND (ProductFilter.ProductID = '+CAST(@ProductID as nvarchar(10))+') AND (FilterValueLanguage.LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+''')
	)
	
	as OrderTable where FilterKeyID=ID
	group by FilterValueName for xml path('''')) AS ListOfOrders
	
	
	 FROM
	(
	SELECT DISTINCT FilterKeyLanguage.Name AS FilterKeyName, FilterKey.DesignType, FilterKey.FilterKeyID as ID,ISNULL(FilterKey.SortNo,999) as FilterSortNo
	FROM   FilterValue INNER JOIN
	       FilterKey ON FilterKey.FilterKeyID = FilterValue.FilterKeyID INNER JOIN
	       FilterKeyLanguage ON FilterKeyLanguage.FilterKeyID = FilterKey.FilterKeyID INNER JOIN
	       ProductFilter ON ProductFilter.FilterValueID = FilterValue.FilterValueID
	WHERE  FilterValue.deleted=0 AND FilterKey.Active=1 AND FilterKey.deleted=0 AND (ProductFilter.ProductID = '+CAST(@ProductID as nvarchar(10))+') AND (FilterKeyLanguage.LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+''')
	) as CustomerTable
	
	) AS TBLALL  order by FilterSortNo
	'
	ELSE
	SELECT @SQL4+='
	SELECT null'
	
	END
	ELSE
	BEGIN
	SELECT @SQL4+='SELECT null'
	END
		/* Eski siparişler cariden alınıyor */
		IF(@ProductDetailShowOldOrder=1) 
		BEGIN
		SELECT @SQL4+='
	 SELECT TOP 10 Currency.CurrencyCode,ProductLanguage.ProductName,InvoiceOrderDetail.Quantity,InvoiceOrderDate,InvoiceOrder.InvoiceOrderReferenceNo,InvoiceOrderDetail.ID,
	 cast( cast( cast(InvoiceOrderDetail.Quantity as decimal(18,2))*cast(InvoiceOrderDetail.Price AS DECIMAL(18,2)) * (1-ISNULL(InvoiceOrderDetail.Discount1,0)/100) * (1-ISNULL(InvoiceOrderDetail.Discount2,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount3,0)/100) 
		 * (1-ISNULL(InvoiceOrderDetail.Discount4,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount5,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount6,0)/100)*
		 (1-ISNULL([InvoiceOrder].Discount1,0)/100) * (1-ISNULL([InvoiceOrder].Discount2,0)/100) * (1-ISNULL([InvoiceOrder].Discount3,0)/100)* (1-ISNULL([InvoiceOrder].Discount4,0)/100)* (1-ISNULL([InvoiceOrder].Discount5,0)/100) as decimal(18,2)) * (TaxRatio/100) AS DECIMAL(18,2) )as TaxPrice,
	
	 cast( (CAST(InvoiceOrderDetail.Price * (1+TaxRatio/100) * (1-ISNULL(InvoiceOrderDetail.Discount1,0)/100) * (1-ISNULL(InvoiceOrderDetail.Discount2,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount3,0)/100) 
	 * (1-ISNULL(InvoiceOrderDetail.Discount4,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount5,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount6,0)/100)*
	 (1-ISNULL([InvoiceOrder].Discount1,0)/100) * (1-ISNULL([InvoiceOrder].Discount2,0)/100) * (1-ISNULL([InvoiceOrder].Discount3,0)/100)* (1-ISNULL([InvoiceOrder].Discount4,0)/100)* (1-ISNULL([InvoiceOrder].Discount5,0)/100) AS DECIMAL(18,2))) AS DECIMAL(18,2))
	 
	AS Price,InvoiceOrderDetail.TaxRatio,InvoiceOrderDetail.InvoiceOrderID ,

	CASE
    WHEN  Cast(InvoiceOrderDetail.Quantity as int ) > isnull( (select Sum(Cast(ISNULL(Quantity,0) as int)) from ProductSupport
										where  InvoiceOrderDetail.ProductID = ProductSupport.ProductID and ProductSupport.InvoiceOrderReferenceNo=InvoiceOrder.InvoiceOrderReferenceNo),0) THEN 1

    ELSE 0
END as Returned

	FROM InvoiceOrderDetail 
	inner join InvoiceOrder on InvoiceOrder.ID=InvoiceOrderDetail.InvoiceOrderID
	inner join Currency on Currency.currencyID=InvoiceOrderDetail.CurrencyID
	inner join ProductLanguage on ProductLanguage.ProductID=InvoiceOrderDetail.ProductID
	
	where
    /*not exists (select * from productsupport where InvoiceOrderReferenceNo= InvoiceOrder.InvoiceOrderReferenceNo)*/
	
  /*Cast(InvoiceOrderDetail.Quantity as int ) > isnull( (select Sum(Cast(ISNULL(Quantity,0) as int)) from ProductSupport*/
		/*								where ProductSupport.InvoiceOrderReferenceNo=InvoiceOrder.InvoiceOrderReferenceNo),0)*/

	/*and*/

	ProductLanguage.LanguageCode='''+cast(@LanguageCodeS as nvarchar)+''' AND InvoiceOrder.CompanyID= 
	(SELECT TOP 1 companyID FROM customer where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''') 
	 AND InvoiceOrderDetail.ProductID='+Cast(@ProductID as nvarchar)+' order by Returned desc,InvoiceOrderDate desc'
	END
	ELSE
	BEGIN
	SELECT @SQL4+=' SELECT null '
	END
	
	IF @PreSales=1
	SELECT @SQL4+=' SELECT  CustomerAddress.*, CartDetail.ProductID, CartDetail.ProductVariationID, 
	       CartDetail.Quantity
	FROM   CustomerAddress LEFT JOIN
	       CartDetail ON CustomerAddress.CustomerAddressID = CartDetail.CustomerAddressID AND ProductID='+Cast(@ProductID as nvarchar)+'
							 where CustomerAddress.CompanyID= 
	(SELECT TOP 1 companyID FROM customer where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''') '
	ELSE
	SELECT @SQL4+=' SELECT null'
	
	/* SET @SQL4a= ' */
	/* SELECT tp.TirePropID, tp.ParrentTirePropID, tp.Name into #tempPC FROM TireProp tp; */
	/* WITH Recursives AS ( */
	/* SELECT TirePropID, ParrentTirePropID, */
	/* CAST(Name AS VARCHAR(MAX)) + ''>'' as Name */
	/* FROM #tempPC */
	/* WHERE ISNULL(ParrentTirePropID,0)=0 */
	/* UNION ALL */
	/* SELECT t.TirePropID, t.ParrentTirePropID, */
	/* r.Name + CAST(t.Name AS VARCHAR(MAX)) + ''>'' */
	/* FROM #tempPC t INNER JOIN */
	/* Recursives r ON t.ParrentTirePropID = r.TirePropID */
	/* ) */
	
	/* '; */
	SET @SQL4b+=@SQL4a;
	/* SET @sql+='SELECT * FROM Recursives'; */
		/* SET @sql+=@sqlRecursiveProps; */
	
	/* SET @SQL4b+=' SELECT tr.TirePropID, substring(tp.Name,1, len(tp.Name)-1) as PropName */
	/* FROM TirePropSizeRelation tr */
	/* LEFT JOIN Recursives tp on tp.TirePropID=tr.TirePropID */
	/* where ProductType in (SELECT ISNULL(ProductType,1) FROM Product where ProductID='+CAST(@ProductID AS NVARCHAR)+') and */
	/* WidthID in (SELECT ISNULL(WidthID,0) FROM Product where ProductID='+CAST(@ProductID AS NVARCHAR)+') and */
	/* HeightID in (SELECT ISNULL(HeightID,0) FROM Product where ProductID='+CAST(@ProductID AS NVARCHAR)+')'; */
	
	/* SET @SQL4b+=' AND DiaID in (SELECT ISNULL(DiaID,0) FROM Product where ProductID='+CAST(@ProductID AS NVARCHAR)+')'; */
	IF @ProductType=1 and @DBName='b2bartlastik'
	SELECT @SQL4b+=' Select distinct ps.ProductPropBrandID, ProductPropBrand.Name as Brand
 from ProductPropSizeRelation ps 
inner join Product p on p.WidthID=ps.WidthID and p.HeightID=ps.HeightID and p.DiaID=ps.DiaID and (Case when ((p.tirefilter&Power(2,2))=Power(2,2)) then 1 else 0 end)=ps.RunFlat
inner join ProductProp as ProductPropBrand on ProductPropBrand.ProductPropID=ps.ProductPropBrandID
Where p.ProductID='''+CAST(@ProductID AS NVARCHAR(50))+''''
else if  @ProductType=2 and @DBName='b2bartlastik'
	SELECT @SQL4b+=' SELECT DISTINCT 
       ps.ProductPropBrandID, 
       ProductPropBrand.Name AS Brand
FROM ProductPropSizeRelation ps
     INNER JOIN Product p ON p.WidthID = ps.RimWidthID
                             AND p.HeightID = ps.RimHeightID
                             AND p.DiaID = ps.RimDiaID
                             AND (CASE
                                      WHEN((p.tirefilter&Power(2,2))=Power(2,2))
                                      THEN 1
                                      ELSE 0
                                  END) = ps.RunFlat
     INNER JOIN ProductProp AS ProductPropBrand ON ProductPropBrand.ProductPropID = ps.ProductPropBrandID
WHERE p.ProductID = '''+CAST(@ProductID AS NVARCHAR(50))+''''
else
SELECT @SQL4b+=' select null where 1=0 '

	
	/* SELECT @SQL4b+=' SELECT distinct ps.ProductPropBrandID, ProductPropBrand.Name as Brand, ps.ProductPropModelID,ProductPropModel.Name as Model */
	/* FROM ProductPropSizeRelation ps */
	/* inner join Product p on p.WidthID=ps.WidthID AND p.HeightID=ps.HeightID AND p.DiaID=ps.DiaID AND (CASE when (p.TireFilter&2=2) then 1 ELSE 0 END)=ps.RunFlat */
	/* inner join ProductProp as ProductPropBrand on ProductPropBrand.ProductPropID=ps.ProductPropBrandID */
	/* inner join ProductProp as ProductPropModel on ProductPropModel.ProductPropID=ps.ProductPropModelID */
	/* inner join ProductProp as ProductPropYear on ProductPropYear.ProductPropID=ps.ProductPropYearID */
	/* inner join ProductProp as ProductPropMotor on ProductPropMotor.ProductPropID=ps.ProductPropMotorID */
	/* Where p.ProductID='''+CAST(@ProductID AS NVARCHAR(50))+''') ' */
	
	declare @sqlseotag nvarchar(2048)=''
	/* SELECT (@SQLURUN+@SQL2+@SQL2a+@SQL3+@SQL3a+@SQL3b+@SQL4+@SQL4b) */
	if @DBName='b2bartlastik'
	set @sqlseotag= '  select url.FriendlyUrl,stl.*
										from ProductSeoTag pst
										JOIN SeoTag st on pst.SeoTagID = st.SeoTagID
										JOIN SeoTagLanguage stl on stl.SeoTagID = st.SeoTagID and stl.LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+'''
										JOIN UrlRewrite ur on ur.cmspageID = 1 and ur.ParameterID = st.SeoTagID
										JOIN UrlRewriteLanguage url on url.UrlRewriteID = ur.UrlRewriteID and url.languagecode = stl.languagecode
										where ProductID = ' + CAST(@ProductID AS NVARCHAR(50));


	else 
	set	@sqlseotag ='select null where 1=0'



	declare @supporttypes nvarchar(2048)=''

	set @supporttypes='use '+@DBNameQ+' 
	select * from ProductSupportTypeLanguage
	where LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+'''
	'
	Exec (@SQLURUN+@SQL2+@SQL2a+@SQL3+@SQL3a+@SQL3b+@SQL4+@SQL4b + @sqlseotag +@supporttypes)
	END
	/* select (@SQLURUN+@SQL2+@SQL2a+@SQL3+@SQL3a+@SQL3b+@SQL4+@SQL4b + @sqlseotag +@supporttypes) */
	
	
/* TRANTYPE 27 - ADEDE GÖRE FİYAT LİSTESİ: ürünün müşteri grubuna (veya @CustomerGroupIDs'e) ait Price satırlarını
   paket adı, depo, min/max adet, iskontolu fiyat (DiscountedPrice) ve liste fiyatı ile döner. Ürün varyasyonluysa boş küme döner.
   NOT: @Expiry NULL ise (varsayılan) dinamik SQL tümüyle NULL olur ve hiçbir sonuç dönmez; liste için @Expiry gönderilmelidir.
        Davranış korunmuştur.
   NOT: @CustomerGroupIDs çağıranın istediği müşteri grubunun fiyatlarını görmesini sağlar; uygulama tarafında
        bu değerin kullanıcıdan gelmediği doğrulanmalıdır. */
IF @Trantype=27
BEGIN

if @ParameterVariant=0
begin

 Set @DiscountOptionString = ' isnull(Price.PriceValue,0)>0 or isnull(Price.PriceRatio,0)>0 '
	if CAST(@DiscountOption AS NVARCHAR)=1
		if @DBName='b2bY3k'
			set @DiscountOptionString = ' isnull(Price.PriceValue,0)>0 and isnull(Price.PriceRatio,0)=0  '
			else
		set @DiscountOptionString='1<>1' 

 select @SQL5 ='	USE ' + @DBNameQ + '; 
 


 	
DECLARE @NoTax bit=1
declare @CurrencyID int =  '+CAST(@CurrencyID AS NVARCHAR(2))+'
declare @CustomerDiscount float=0 
declare @CustomerGroupDiscount float=0
declare @CustomerGroupID int=0

declare @Saleprice float=0
declare @CurrencyTokenChanged NVARCHAR(3)
declare @CurrencyCodeChanged NVARCHAR(3)
 

if @CurrencyID =-1 
Begin
select top 1 @CurrencyID=CartCurrencyID from [language] where code='''+@LanguageCodeS+'''
End
else if @CurrencyID <>0 
select @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken, @CurrencyCodeChanged=CurrencyCode from Currency where CurrencyID=@CurrencyID


 

'IF @CustomerID is null or @CustomerID='00000000-0000-0000-0000-000000000000'
				select @SQL5+='select @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=0  ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@NoTax=isnull(CustomerGroup.NoTax,0) from  CustomerGroup  where  CustomerGroup.isDefault=1 '
			ELSE
				select @SQL5+=' select @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=isnull(Customer.Discount,0)  ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from  Customer inner join  CustomerGroup ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID  where  Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''



	BEGIN
	SELECT @SQL5+=

	' 
	Select PackageName,	isnull(FixedPurchaseCount,0) as FixedPurchaseCount,	DepotName,	PriceID,	MinQuantity,	MaxQuantity,	CurrencyToken,
	
	CAST(IIF(ISNULL(PriceValue,0)=0,Price * ( 1- Discount1/100)* ( 1- Discount2/100)* ( 1- Discount3/100)* ( 1- Discount4/100)* ( 1- Discount5/100)* ( 1- Discount6/100) * ( 1- Discount7/100) * ( 1- Discount8/100)* ( 1- Discount9/100)* ( 1- Discount10/100) * ( 1- Discount11/100) * ( 1- Discount12/100)* ( 1- Discount13/100)* ( 1- Discount14/100) ,PriceValue )* (IIF(@NoTax = 1, 0, TaxRatio) + 100) / 100 AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) As Price, PriceNormal,PriceCode,PriceRatio
	into #Prova
	 from ( '
	END
				 
 
 SELECT @SQL5+='
 select isnull(PackageLanguagePrice.PackageName,PackageLanguage.PackageName) as PackageName,
 isnull(Price.FixedPurchaseCount,0) as FixedPurchaseCount,Depot.DepotName,price.PriceID,price.MinQuantity,price.MaxQuantity,
 Product.TaxRatio,
 '
SELECT @SQL5 += '
								 isnull(DiscountID,0) as DiscountID,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount1,0)) AS Discount1,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount2,0)) AS Discount2,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount3,0)) AS Discount3,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount4,0)) AS Discount4,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount5,0)) AS Discount5,
									IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount6,0)) AS Discount6, '

								SELECT @SQL5 += '
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount AS NVARCHAR(10)) + ') AS Discount7,
										CASE	
											WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
											isnull(cast(Price.PriceRatio as decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),0)
											ELSE
		 									0
											end AS Discount13,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerGroupDiscount AS NVARCHAR(10)) + ') AS Discount14,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerExtraDiscount AS NVARCHAR(10)) + ') AS Discount12,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount1 AS NVARCHAR(10)) + ') AS Discount8,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount2 AS NVARCHAR(10)) + ') AS Discount9,
									IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount3 AS NVARCHAR(10)) + ') AS Discount10,
									IIF(' + @DiscountOptionString + ',0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11,
								
								'
 SELECT @SQL5 += ' CAST('
						IF @CurrencyID <> 0 SELECT @SQL5 += ' Currency.saleprice /@Saleprice *'
						SELECT @SQL5 += ' iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033''),Price.PriceValue,Price.Price)
						*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10)) 
						IF @TaxInRatio = 1 or @TaxInRatio = 2	SELECT @SQL5 +='*(Product.TaxRatio+100)/100 ' 
						SELECT @SQL5 +='   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as Price, '

select @SQL5+='
 cast(isnull(iif(isnull(Price.PriceValue,0)>0,Price.PriceValue,NULL),Price.Price) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PriceNormal,
 Price.PriceValue,
 Currency.CurrencyToken,Price.PriceCode,cast(Price.PriceRatio AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PriceRatio from price 
	inner join Product on Product.ProductID=Price.ProductID and Product.productID ='''+CAST(@ProductID AS NVARCHAR(100))+'''
							LEFT JOIN Brand ON Product.BrandID = Brand.BrandID 
	
	'
 

  

 
 
 select @SQL5 +='    inner join customergroup on  customergroup.customergroupID=price.customergroupID 
  inner join Currency on Currency.CurrencyID=Price.CurrencyID  
 
  left Outer join Depot on Price.DepotCode=Depot.DepotCode 
							

						 	  LEFT OUTER JOIN
                         Discount RIGHT OUTER JOIN
                         Customer ON Discount.CustomerDiscountID = Customer.CustomerDiscountID ON Product.ProductDiscountID = Discount.ProductDiscountID and Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''  and Discount.Expiry='''+REPLACE(CAST(@Expiry AS NVARCHAR(100)), '''', '''''')+'''
                      LEFT OUTER JOIN   Champaign ON Product.ProductChampaignID = Champaign.ProductChampaignID AND Customer.CustomerChampaignID = Champaign.CustomerChampaignID
					      left join PackageLanguage on PackageLanguage.PackageID=Product.PackageID and PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
       	  LEFT JOIN  PackageLanguage as PackageLanguagePrice  WITH (NOLOCK) on  PackageLanguagePrice.PackageID=Price.PackageID and PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+''''
 
   SELECT @SQL5+=' LEFT JOIN CompanyBrand ON Brand.BrandID = CompanyBrand.BrandID '
							  if CAST(ISNULL(@CompanyID,0) as NVARCHAR(25))<>'0'
                                     SELECT @SQL5+='    AND CompanyBrand.CompanyID = '+CAST(ISNULL(@CompanyID,0) as NVARCHAR(25))

						
							
 
  select @SQL5 +=' 
 where   	        
  Product.Deleted=0 AND Product.Active=1 AND Product.ProductID='+CAST(@ProductID AS NVARCHAR)+'  AND (CompanyBrand.PlatformID is null or   not CompanyBrand.PlatformID & ' + CAST(@PlatformID AS NVARCHAR(2)) + '=' + CAST(@PlatformID AS NVARCHAR(2))  +') and '

  /* GÜVENLİK: @CustomerGroupIDs 'IN (...)' içine tırnaksız ekleniyordu -> SQL injection (25 karaktere kadar).
     Sadece rakam, virgül ve boşluk kabul edilir; başka karakter orijinalde de sözdizimi hatası veriyordu. */
  IF @CustomerGroupIDs IS NOT NULL AND CAST(@CustomerGroupIDs AS NVARCHAR(25)) COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
  BEGIN
	RAISERROR (N'Geçersiz CustomerGroupIDs değeri.', 16, 1)
	RETURN
  END

  if @CustomerGroupIDs is null
   select @SQL5 +='
   customergroup.customergroupID= isnull((select customergroupID from customer where customerID='''+CAST(@CustomerID AS NVARCHAR(100))+'''),(select customergroupID from customergroup where isdefault=1))  '
   else
    select @SQL5 +='
   customergroup.customergroupID in ('+CAST(ISNULL(@CustomerGroupIDs,0) as NVARCHAR(25))+') '

	   select @SQL5 +='
  ) AS tbl  order by FixedPurchaseCount,MinQuantity

  if (select COUNT(PriceID) from #Prova as TblProva where TblProva.MinQuantity>0 or TblProva.MaxQuantity>0) >0
select cast(isnull(MinQuantity,0) as nvarchar(50)) +''-''+cast(isnull(MaxQuantity,0) as nvarchar(50))+'' ''+PackageName as PackageName,FixedPurchaseCount,DepotName,PriceID,MinQuantity,MaxQuantity,CurrencyToken ,Price as DiscountedPrice,PriceNormal as Price,PriceCode,PriceRatio from #Prova as TblProva order by TblProva.Price desc
else
select     PackageName,
    FixedPurchaseCount,
    DepotName,
    PriceID,
    MinQuantity,
    MaxQuantity,
    CurrencyToken,
    Price AS DiscountedPrice,
    PriceNormal AS Price,
    PriceCode,
    PriceRatio from #Prova as TblProva order by TblProva.Price desc
 
 '
  end
 else
 begin
   select @SQL5 +=' select null where 1=0'
 end
EXEC SP_EXECUTESQL @SQL5
/* select @SQL5 */
END/* Pricea bakarak adede göre fiyata bakıcak */



/* TRANTYPE 6 - VARYASYON ID BULMA: @degerler'deki (virgülle ayrılmış) VariationValueID'lere göre ürünün ProductVariationID'sini döner. */
IF @Trantype=6 /* getProductVariationID */
BEGIN

Set  @Counter= len(@degerler) - len(replace(@degerler, ',', ''))



if @Counter=0
set @value1=@degerler
else
set @value1 =(SELECT SUBSTRING(@degerler, 0,  CHARINDEX(',',@degerler ) ))


if not @value1 is null
set @SqlString+=' and ProductVariation.VariationValueID1=' + @value1


if @Counter>=1
Begin
set @value2 =(SELECT replace(@degerler,@value1+',',''))
set @Value2=SUBSTRING(@value2,0,LEN(@value2) - CHARINDEX (',', @value2)+1)
set @SqlString+=' and ProductVariation.VariationValueID2=' + @value2
End

if @Counter>=2
Begin
set @value3 =(SELECT SUBSTRING(replace(@degerler,@value1+','+@value2+',',''), 0,1000))
set @SqlString+=' and ProductVariation.VariationValueID3=' + @value3
End

if @Counter>=3
Begin
set @value4 =(SELECT SUBSTRING(replace(@degerler,@value1+','+@value2+','+@value3+',',''), 0,1000))
set @SqlString+=' and ProductVariation.VariationValueID4=' + @value4
End





/* GÜVENLİK: @degerler'den ayrılan değerler (@value1..4) SQL'e tırnaksız (sayı olarak) ekleniyordu -> SQL injection
   (her biri 20 karaktere kadar, örn. '1;DROP TABLE X'). Sadece rakam, boşluk, nokta, +/- kabul edilir; çift tire (yorum) reddedilir.
   Geçersiz değer orijinalde de dönüşüm/sözdizimi hatası veriyordu. NULL değerler (kullanılmayanlar) kontrol dışıdır. */
IF EXISTS (SELECT 1 FROM (VALUES (@value1), (@value2), (@value3), (@value4)) AS V(X)
           WHERE X COLLATE Latin1_General_BIN LIKE N'%[^0-9 .+-]%' OR X LIKE N'%-[-]%')
BEGIN
	RAISERROR (N'Geçersiz degerler değeri.', 16, 1)
	RETURN
END

set @strCounter=cast(@Counter+2 as nvarchar(500));

	SELECT @SQL1 = 'use '+@DBNameQ+';SELECT ProductVariationID  from       ProductVariation 
						WHERE (ProductVariation.Active = 1) AND ProductVariation.ProductID='+CAST(@ProductID AS NVARCHAR)+' 
						'
						SELECT @SQL1 +=@SqlString
				exec (@SQL1)			
END
/* TRANTYPE 7 - VARYASYON DEĞERLERİ: @degerler boşsa ilk seviye varyasyon değerlerini (stok, fiyat, renk, resim),
   doluysa seçilen değerlere göre bir sonraki seviyenin değerlerini döner. */
IF @Trantype=7 /* getvariations */
BEGIN

if (@degerler = '' or @degerler is null)
begin
	set @SQL1+='
	use '+@DBNameQ+'

BEGIN
  SELECT DISTINCT
    VariationValue1.SortNo,
    VariationValue1.VariationKeyID,
    VariationValue1.VariationValueID,
    VariationValueLanguage1.Name AS VariationValueName,
    ProductVariation.ProductID,
    VariationValue1.ImageUrl,
    VariationValue1.Color,
    CASE
      WHEN ProductVariation.VariationValueID2 IS NULL THEN ISNULL(ROUND(ProductVariation.stockNumber, 0), 0) - ISNULL(ProductVariation.StockNumberBuffer, 0) - ISNULL(tbl.CartQuantity, 0)
      ELSE 0
    END AS StockNumber,
    Price.Price,
    Price.PriceID,
    currency.CurrencyToken

  FROM ProductVariation
  INNER JOIN Product AS TempTbl
    ON TempTbl.ProductID = ProductVariation.ProductID
  LEFT JOIN VariationValue AS VariationValue1
    ON VariationValue1.VariationValueID = ProductVariation.VariationValueID1
  INNER JOIN VariationValueLanguage AS VariationValueLanguage1
    ON VariationValue1.VariationValueID = VariationValueLanguage1.VariationValueID
    AND VariationValueLanguage1.LanguageCode = '''+@LanguageCodeS+'''
  LEFT JOIN (SELECT
    CartDetail.Quantity AS CartQuantity,
    ProductVariationID
  FROM CartDetail
  WHERE CartDetail.CartTime = 1
  AND CartDetail.ExpiryDate > GETDATE()) AS TBL
    ON ProductVariation.ProductVariationID = tbl.ProductVariationID      /*Çağrı Varyasyon tablosunda fiyat da dönmesi için*/
  LEFT JOIN Price
    ON price.ProductID = ProductVariation.ProductID
    AND ProductVariation.ProductVariationID = Price.ProductVariationID
  LEFT JOIN Currency
    ON Price.CurrencyID = Currency.CurrencyID
  WHERE (ProductVariation.Active = 1)
  AND TempTbl.ProductID = '+CAST(@ProductID AS NVARCHAR)+' 
END

	'
end
else
begin

Set  @Counter= len(@degerler) - len(replace(@degerler, ',', ''))





if @Counter=0
set @value1=@degerler
else
set @value1 =(SELECT SUBSTRING(@degerler, 0,  CHARINDEX(',',@degerler ) ))


if not @value1 is null
set @SqlString+=' and ProductVariation.VariationValueID1=' + @value1

if @Counter>=1
Begin
set @value2 =(SELECT SUBSTRING(replace(@degerler,@value1+',',''), 0,1000))
set @SqlString+=' and ProductVariation.VariationValueID2=' + @value2
End

if @Counter>=2
Begin
set @value3 =(SELECT SUBSTRING(replace(@degerler,@value1+','+@value2+',',''), 0,1000))
set @SqlString+=' and ProductVariation.VariationValueID3=' + @value3
End

if @Counter>=3
Begin
set @value4 =(SELECT SUBSTRING(replace(@degerler,@value1+','+@value2+','+@value3+',',''), 0,1000))
set @SqlString+=' and ProductVariation.VariationValueID4=' + @value4
End

/* GÜVENLİK: @degerler'den ayrılan değerler (@value1..4) SQL'e tırnaksız (sayı olarak) ekleniyordu -> SQL injection
   (her biri 20 karaktere kadar, örn. '1;DROP TABLE X'). Sadece rakam, boşluk, nokta, +/- kabul edilir; çift tire (yorum) reddedilir.
   Geçersiz değer orijinalde de dönüşüm/sözdizimi hatası veriyordu. NULL değerler (kullanılmayanlar) kontrol dışıdır. */
IF EXISTS (SELECT 1 FROM (VALUES (@value1), (@value2), (@value3), (@value4)) AS V(X)
           WHERE X COLLATE Latin1_General_BIN LIKE N'%[^0-9 .+-]%' OR X LIKE N'%-[-]%')
BEGIN
	RAISERROR (N'Geçersiz degerler değeri.', 16, 1)
	RETURN
END

set @strCounter=cast(@Counter+2 as nvarchar(500));

	SELECT @SQL1 = 'use '+@DBNameQ+';SELECT distinct   VariationValue'+@strCounter+' .VariationKeyID,      VariationValue'+@strCounter+' .VariationValueID,   VariationValueLanguage'+@strCounter+' .Name AS VariationValueName,   VariationValue'+@strCounter+' .SortNo as SortNo,   VariationValue'+@strCounter+' .Color as Color,   VariationValue'+@strCounter+' .ImageUrl as ImageUrl, 
	 CASE when not ProductVariation.VariationValueID'+cast(@Counter+1 as nvarchar)+' is null then Null
	else isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0) 
	End as StockNumber  
	from       ProductVariation INNER JOIN
		 Product ON Product.ProductID = ProductVariation.ProductID 
		 '

		  	  SELECT @SQL1 +='inner join            VariationValue as VariationValue'+@strCounter+' on  VariationValue'+@strCounter+'.VariationValueID = ProductVariation.VariationValueID'+@strCounter+' INNER JOIN
                         VariationValueLanguage as VariationValueLanguage'+@strCounter+' ON VariationValue'+@strCounter+'.VariationValueID =  VariationValueLanguage'+@strCounter+' .VariationValueID   AND  VariationValueLanguage'+@strCounter+'.LanguageCode ='''+@LanguageCodeS+''''

		SELECT @SQL1 +='				 	 Left join (select CartDetail.Quantity as CartQuantity,ProductVariationID from CartDetail where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()
                        ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
						WHERE  
						(Product.Active = 1) AND (ProductVariation.Active = 1) AND (Product.Deleted = 0)  AND Product.ProductID='+CAST(@ProductID AS NVARCHAR)+' 
						'
						SELECT @SQL1 +=@SqlString
						
						SELECT @SQL1 +='
						order by SortNo'
end								
				exec (@SQL1)	
				/* select @sql1 */
END
/* TRANTYPE 5 - 360 DERECE / FLIPPER RESİMLERİ: @ImageType '1' ise 360 derece, '2' ise flipper, diğer durumda tüm aktif ürün resimleri. */
IF @Trantype=5 /* flipper veya 360 derece resimleri getir */
BEGIN
 	SELECT @SQL1=
	' Use '+@DBNameQ+'; 
	 
	'
	SELECT @SQL1+=
	' SELECT DISTINCT ProductImages.ImageUrl,SortNo, isnull(VariationValueID,0) as  VariationValueID,ProductImages.ImageDescription  FROM ProductImages
	WHERE ProductID='+ CAST(@ProductID AS NVARCHAR) +'  AND Active=1'
	IF(@ImageType='1')
	BEGIN
	SELECT @SQL1+=' AND ProductImages.rotate360=1'
	END
	IF(@ImageType='2')
	BEGIN
	SELECT @SQL1+=' AND ProductImages.flipper=1'
	END

	SELECT @SQL1+=' order by SortNo,ImageUrl ASC'

	exec (@SQL1)
END










/*Get Product Price List, Liste ekranında popover fiyat gösterimi için yazıldı */
/* TRANTYPE 5000 - FİYAT LİSTESİ POPOVER: ürünün tüm aktif müşteri gruplarındaki fiyat ve ALIŞ fiyatlarını döner.
   NOT: Ön yüzden çağrıldığında tüm grupların fiyatları ve alış (maliyet) fiyatı herkese açılıyor; yetki kontrolü uygulamada olmalı. */
IF(@Trantype=5000) 
BEGIN
DECLARE @SQLprice NVARCHAR(MAX)=''
	SET @SQLprice='USE '+@DBNameQ+'; 
			SELECT  
			CASE 
			WHEN Product.TaxIn=1 THEN CAST(IIF(ISNULL(Price.PriceValue,0)=0,Price.Price*(Product.TaxRatio+100)/100,Price.PriceValue *(Product.TaxRatio+100)/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) 
			WHEN Product.TaxIn=0 THEN CAST(IIF(ISNULL(Price.PriceValue,0)=0,Price.Price,Price.pricevalue) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) 
			END AS Price,
			CASE WHEN Product.TaxIn=1 THEN CAST(Price.PurchasePrice*(Product.TaxRatio+100)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) 
			WHEN Product.TaxIn=0 THEN CAST(Price.PurchasePrice AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) 
			END AS PurchasePrice, 
			Currency.CurrencyToken, CustomerGroup.CustomerGroupName
			FROM Product  inner join Price on Product.ProductID=Price.ProductID 
			inner join CustomerGroup on CustomerGroup.CustomerGroupID = Price.CustomerGroupID and isnull(CustomerGroup.Active,1)=1
			inner join Currency on Currency.CurrencyID=isnull(Price.CurrencyID,1)
			WHERE (Product.Deleted=0) AND (Product.ProductID ='+CAST(@ProductID AS NVARCHAR(50))+' ) 
			Order by CustomerGroup.CustomerGroupID, Price.PriceID asc
			';



	EXEC(@SQLprice);

END

/* TRANTYPE 5001 - DEPO STOK POPOVER: ürünün depo bazında stok miktarını (b2bartlastik'te fiyat/alış fiyatıyla) döner.
   NOT: Alış fiyatı (PurchasePrice) da dönüyor; yukarıdaki yetki notu burada da geçerli. */
IF(@Trantype=5001) /*Get Product Stock List, Liste ekranında popover stok depo gösterimi için yazıldı */
BEGIN
DECLARE @SQLdepotlist NVARCHAR(MAX)=''
if @DBName='b2bartlastik'
BegIN
SET @SQLdepotlist='USE '+@DBNameQ+'; 
	select d.DepotName, Sum(isnull(s.StockNumber,0)-isnull(s.StockNumberBuffer,0)) as StockNumber, 
	ISNULL(p.CriticStockNumber,0) as CriticStockNumber,
	CASE WHEN p.TaxIn=1 THEN CAST(Price.PurchasePrice*(p.TaxRatio+100)/100 AS DECIMAL(18,2)) 
	WHEN p.TaxIn=0 THEN CAST(Price.PurchasePrice AS DECIMAL(18,4)) 
	END AS PurchasePrice, 
	CASE 
	WHEN p.TaxIn=1 THEN CAST(Price.Price*(p.TaxRatio+100)/100 AS DECIMAL(18,2)) 
	WHEN p.TaxIn=0 THEN CAST(Price.Price AS DECIMAL(18,4)) 
	END AS Price,  
	Currency.CurrencyToken
	from Stock s 
	inner join Depot d on d.DepotID=s.DepotID 
	inner join Product p on p.ProductID=s.ProductID
	LEFT JOIN Price  ON p.ProductID = price.ProductID and d.CustomerGroupID=Price.CustomerGroupID
	LEFT join Currency on Currency.CurrencyID=isnull(Price.CurrencyID,1)
	WHERE  s.ProductID='+CAST(@ProductID AS NVARCHAR(50))+' group by d.DepotName, p.TaxIn, p.TaxRatio, Price.Price, Price.PurchasePrice, Currency.CurrencyToken,p.CriticStockNumber
	having Sum(isnull(s.StockNumber,0)-isnull(s.StockNumberBuffer,0))>0
	'

	END

	ELSE
	BEGIN
			/* Çağrı Stokta olmasa bile depoları göster parametresi için yapıldı */
	SET @SQLdepotlist='USE '+@DBNameQ+'; 

	declare @showdepotstock int
	set @showdepotstock=(select count(parameterstock) from dealersettings where (ParameterStock &16)=16)
	select d.DepotName, SUM(ISNULL(S.StockNumber, 0) - ISNULL(s.StockNumberBuffer, 0)) AS StockNumber, ISNULL(Product.CriticStockNumber,0) as CriticStockNumber, cast(Price.PurchasePrice * (Product.TaxRatio+100)/100  AS DECIMAL(18,2))  as PurchasePrice from Stock s 
	inner join Product  on  Product.ProductID=s.ProductID 
	inner join Depot d on d.DepotID=s.DepotID  and ISNULL(d.active,1)=1  and isnull(d.ParameterDepot,0)&2!=2
	left join Price  on  Price.ProductID=Product.ProductID 
	'

	/* left yaptım çünkü art lastikte */
/* if @DBName='b2bartlastik' */
/* SET @SQLdepotlist+=' and Price.DepotID=d.DepotID ' */
	/* Çağrı Stokta olmasa bile depoları göster parametresi için yapıldı */
	/* Çağrı sadece aktif depolar gösterecek sekilde düzenlendi. */
	SET @SQLdepotlist+='	WHERE  

	s.StockNumber>=
	case when @showdepotstock=1 then 
	0
	else
	1
	end

	and
	Price.CustomerGroupID='+CAST(@CustomerGroupID AS NVARCHAR(50))+'  
	and s.ProductID='+CAST(@ProductID AS NVARCHAR(50))+' group by Price.PurchasePrice,d.DepotName,Product.TaxRatio,Product.CriticStockNumber;'


	END
		EXEC(@SQLdepotlist);
		/* select @SQLdepotlist */
END

/* and Price.DepotID=d.DepotID sildim keskide patladı, artlastik için konduysa ikisini kontrol et */

/* TRANTYPE 5002 - TESLİMAT NOTU: ürünün stokta olduğu, en ucuz fiyatlı deponun teslimat notunu (DeliveryNote) döner. */
IF(@Trantype=5002) /*Get Product Stock List, Liste ekranında popover stok depo gösterimi için yazıldı */
BEGIN

SET @SQL1='USE '+@DBNameQ+';
select top 1
DepotLanguage.DeliveryNote
from
                         Depot INNER JOIN
						 DepotLanguage ON DepotLanguage.DepotID = Depot.DepotID
						 Inner Join 
						
						 (
select 
MIN(cast(Price.Price as decimal (18,2))) as Price ,Price.DepotID from
Price inner join CustomerGroup on Price.CustomerGroupID=CustomerGroup.CustomerGroupID and not Price.DepotID is null
Inner Join Product on Product.ProductID=Price.ProductID 
inner join Stock on Stock.ProductID=Product.ProductID and Stock.DepotID=Price.DepotID 
where  
		  Price.Price > 0 and Price.Purchaseprice >0 and stock.stockNumber>0  and Product.ProductID='+CAST(@ProductID AS NVARCHAR(50))+'  
group by Price.DepotID
)  tbl on Depot.DepotID =tbl.DepotID where   DepotLanguage.LanguageCode='''+@LanguageCodeS+'''
order by 1 asc
'
/* SET @SQL1='USE '+@DBName+'; */
/* SELECT  top 1    DepotLanguage.DeliveryNote */
/* FROM            Stock INNER JOIN */
/* Depot ON Stock.DepotID = Depot.DepotID INNER JOIN */
/* DepotLanguage ON DepotLanguage.DepotID = Depot.DepotID   INNER JOIN */
/* Price ON Stock.ProductID = Price.ProductID and Price.DepotID=Stock.DepotID */
/* WHERE        (Stock.ProductID = '+CAST(@ProductID AS NVARCHAR(50))+' ) AND (Stock.StockNumber >4) and DepotLanguage.LanguageCode='''+@LanguageCode+''' */
/* ORDER BY Depot.OfficeCode desc, Price.PurchasePrice,Stock.StockNumber asc' */
exec (@SQL1);
END


SET @SQL1='USE '+@DBNameQ+';'

		/* Eski siparişler cariden alınıyor */
/* TRANTYPE 1 - ESKİ SİPARİŞLER: müşterinin firmasına ait, bu ürünü içeren son 10 fatura satırını (iade durumu ile) döner.
   NOT: Firma @CustomerID'den bulunur; @CustomerID uygulamada oturumdan gelmelidir (aksi halde IDOR). */
if @Trantype=1
		BEGIN
		SELECT @SQL1+='
	 SELECT TOP 10 Currency.CurrencyCode,ProductLanguage.ProductName,InvoiceOrderDetail.Quantity,InvoiceOrderDate,InvoiceOrder.InvoiceOrderReferenceNo,InvoiceOrderDetail.ID,
	 cast( cast( cast(InvoiceOrderDetail.Quantity as decimal(18,2))*cast(InvoiceOrderDetail.Price AS DECIMAL(18,2)) * (1-ISNULL(InvoiceOrderDetail.Discount1,0)/100) * (1-ISNULL(InvoiceOrderDetail.Discount2,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount3,0)/100) 
		 * (1-ISNULL(InvoiceOrderDetail.Discount4,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount5,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount6,0)/100)*
		 (1-ISNULL([InvoiceOrder].Discount1,0)/100) * (1-ISNULL([InvoiceOrder].Discount2,0)/100) * (1-ISNULL([InvoiceOrder].Discount3,0)/100)* (1-ISNULL([InvoiceOrder].Discount4,0)/100)* (1-ISNULL([InvoiceOrder].Discount5,0)/100) as decimal(18,2)) * (TaxRatio/100) AS DECIMAL(18,2) )as TaxPrice,
	
	 cast( (CAST(InvoiceOrderDetail.Price * (1+TaxRatio/100) * (1-ISNULL(InvoiceOrderDetail.Discount1,0)/100) * (1-ISNULL(InvoiceOrderDetail.Discount2,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount3,0)/100) 
	 * (1-ISNULL(InvoiceOrderDetail.Discount4,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount5,0)/100)* (1-ISNULL(InvoiceOrderDetail.Discount6,0)/100)*
	 (1-ISNULL([InvoiceOrder].Discount1,0)/100) * (1-ISNULL([InvoiceOrder].Discount2,0)/100) * (1-ISNULL([InvoiceOrder].Discount3,0)/100)* (1-ISNULL([InvoiceOrder].Discount4,0)/100)* (1-ISNULL([InvoiceOrder].Discount5,0)/100) AS DECIMAL(18,2))) AS DECIMAL(18,2))
	 
	AS Price,InvoiceOrderDetail.TaxRatio,InvoiceOrderDetail.InvoiceOrderID ,

	CASE
    WHEN  Cast(InvoiceOrderDetail.Quantity as int ) > isnull( (select Sum(Cast(ISNULL(Quantity,0) as int)) from ProductSupport
										where  InvoiceOrderDetail.ProductID = ProductSupport.ProductID and ProductSupport.InvoiceOrderReferenceNo=InvoiceOrder.InvoiceOrderReferenceNo),0) THEN 1

    ELSE 0
END as Returned

	FROM InvoiceOrderDetail 
	inner join InvoiceOrder on InvoiceOrder.ID=InvoiceOrderDetail.InvoiceOrderID
	inner join Currency on Currency.currencyID=InvoiceOrderDetail.CurrencyID
	inner join ProductLanguage on ProductLanguage.ProductID=InvoiceOrderDetail.ProductID
	
	where
    /*not exists (select * from productsupport where InvoiceOrderReferenceNo= InvoiceOrder.InvoiceOrderReferenceNo)*/
	
  /*Cast(InvoiceOrderDetail.Quantity as int ) > isnull( (select Sum(Cast(ISNULL(Quantity,0) as int)) from ProductSupport*/
		/*								where ProductSupport.InvoiceOrderReferenceNo=InvoiceOrder.InvoiceOrderReferenceNo),0)*/

	/*and*/

	ProductLanguage.LanguageCode='''+cast(@LanguageCodeS as nvarchar)+''' AND InvoiceOrder.CompanyID= 
	(SELECT TOP 1 companyID FROM customer where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''') 
	 AND InvoiceOrderDetail.ProductID='+Cast(@ProductID as nvarchar)+' order by Returned desc,InvoiceOrderDate desc'
	 	exec  (@SQL1)
	
	END

/* TRANTYPE 2 - DESTEK TİPLERİ: seçili dildeki ProductSupportTypeLanguage kayıtlarını döner.
   NOT (gereksiz): @SQL1 zaten 'USE ...;' ile başlıyor, ikinci 'use' tekrarıdır (zararsız). */
if @Trantype=2
		BEGIN
		SELECT @SQL1+='use '+@DBNameQ+' 
	select * from ProductSupportTypeLanguage
	where LanguageCode = '''+cast(@LanguageCodeS as nvarchar)+'''
	'
		exec  (@SQL1)
	End

/* TRANTYPE 3 - LASTİK/JANT UYUMLU MARKALAR: @ProductType 1 (lastik) veya 2 (jant) için ürün ölçüsüne uyan araç markalarını döner;
   diğer @ProductType değerlerinde sonuç dönmez. */
	if @Trantype=3
Begin
	IF @ProductType=1 
	SELECT @SQL1+=' Select distinct ps.ProductPropBrandID, ProductPropBrand.Name as Brand
	from ProductPropSizeRelation ps 
	inner join Product p on p.WidthID=ps.WidthID and p.HeightID=ps.HeightID and p.DiaID=ps.DiaID and (Case when ((p.tirefilter&Power(2,2))=Power(2,2)) then 1 else 0 end)=ps.RunFlat
	inner join ProductProp as ProductPropBrand on ProductPropBrand.ProductPropID=ps.ProductPropBrandID
	Where p.ProductID='''+CAST(@ProductID AS NVARCHAR(50))+''''
	else if  @ProductType=2
	SELECT @SQL1+=' SELECT DISTINCT 
	ps.ProductPropBrandID, 
	ProductPropBrand.Name AS Brand
	FROM ProductPropSizeRelation ps
	INNER JOIN Product p ON p.WidthID = ps.RimWidthID
	AND p.HeightID = ps.RimHeightID
	AND p.DiaID = ps.RimDiaID
	AND (CASE
	WHEN((p.tirefilter&Power(2,2))=Power(2,2))
	THEN 1
	ELSE 0
	END) = ps.RunFlat
	INNER JOIN ProductProp AS ProductPropBrand ON ProductPropBrand.ProductPropID = ps.ProductPropBrandID
	WHERE p.ProductID = '''+CAST(@ProductID AS NVARCHAR(50))+''''
	exec  (@SQL1)
END
GO