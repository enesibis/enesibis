SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO



/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _ProcCart
   Düzeltilen SQL injection noktaları (normal değerlerde üretilen SQL ve dönen kolonlar aynı):
     @DBName           : USE / FROM içinde 11 yerde HAM ekleniyordu (TranType 2'de "[..]" içinde ama "]" ile kaçılabiliyordu)
                         -> QUOTENAME (@DBNameQ). İç içe EXEC çağrısında metin olarak giden DB adı tırnak kaçışlı (@DBNameS).
     @CartID           : TranType 9'da "ID in (...)" içine HAM giriyordu (DELETE sorgusu!) -> sadece rakam/virgül/boşluk.
                         TranType 6/8'de bazı dallarda int kontrolü olmadan metne giriyordu -> tek sayı olmalı.
     @LanguageCode     : 32 yerde tırnak kaçışı olmadan '...' içine ekleniyordu -> @LanguageCodeS.
     @PriceBy          : kolon adı olarak ekleniyor (Currency.<PriceBy>) -> sadece harf/rakam/alt çizgi.
     @VariationValueID : parçaları (@value1..4) tırnaksız sayı olarak ekleniyordu -> sadece sayı karakterleri.
     @FilterExpiry     : INSERT içinde tırnaksız ekleniyordu -> sadece sayı karakterleri.
     @ProductNote, @ProductOptionIDS, @CouponCode, @UseCurrencyType, @CurrencyPriceType : tırnak kaçışı eklendi.
   Geçersiz değerlerde artık "Invalid parameter: ..." hatası dönüyor (orijinalde bu değerler zaten SQL hatası verirdi
   ya da injection'a açıktı).
   NOT (yetkilendirme): @CustomerID, @CompanyID, @UserAccountID uygulamadan geliyor; sepet okuma/silme/ekleme bu
        değerlere göre yapılıyor. Uygulama bunları oturumdan almalı, aksi halde başka müşterinin sepeti okunup
        değiştirilebilir (IDOR).
   NOT: @CurrencyID NVARCHAR(2), @PriceDecimal NVARCHAR(1) ile metne çevriliyor: @CurrencyID >= 100 veya
        @PriceDecimal >= 10 olursa "Arithmetic overflow" hatası alınır.
   NOT: Firmaya özel davranışlar DB adıyla koda gömülü (b2btudem, b2bsaygili, b2bogretmenevde, b2bsimkon, b2bdurlas,
        b2bdurmuslar, demo3, b2bHRS, b2bpanoto, b2beurobump, b2barfel, b2bmaspar, B2BArtlastik). Parametreye taşınmalı.
   NOT: Ana DB adı sabit "_TestShopproMain" yazılmış (BankGlobalMessages, Bank). Canlıda adı farklıysa hata verir.
   GEREKSİZ (kullanılmayan parametreler, uygulama gönderdiği için bırakıldı): @RowStartIndex, @RowEndIndex,
        @SortExpression, @CityID, @Desi, @DeliveryCustomerAddressID, @BillingCustomerAddressID, @OrderNote,
        @ShippingCompanyID, @ShippingPrice, @ShippingTaxRatio, @DiscountRate, @ExchangePrice, @ExchangePriceToChange,
        @CartName, @Checked, @BonusTable, @CartItems, @CartIDs, @DiscountType, @DeliveryDate, @LicenceFormID,
        @LittleCart, @OrderID, @UseGifts, @ExpiryPeriod, @SpecialDiscount, @String, @CouponValue, @CouponChangeID,
        @Active, @ProductVariationIDS, @PlatformID.
   GEREKSİZ: Çok sayıda "select @SQL..." hata ayıklama satırı ve eski kod blokları yorum içinde duruyor.
   ================================================================================================== */
ALTER PROC [dbo].[_ProcCart]
@DBName							SYSNAME,
@Trantype						INT=NULL,
@RowStartIndex					int=0,
@RowEndIndex					int=1000000,
@SortExpression					nvarchar(100)='ProductCode',
@CartID							nvarchar(1000)=NULL,
@CustomerID						UNIQUEIDENTIFIER=NULL,
@CustomerCookieID				UNIQUEIDENTIFIER=null,
@ProductID						INT=NULL,
@ProductVariationID				INT=NULL,
@VariationID					int=NULL,
@Quantity						FLOAT=NULL,
@CampaignID						INT=NULL,
@LanguageCode					VARCHAR(3)=NULL,
@CustomerGroupID				INT=NULL,
@MaxQuantity					INT=NULL,
@CityID							INT=NULL,
@Desi							FLOAT=NULL,
@DeliveryCustomerAddressID		INT=NULL,
@BillingCustomerAddressID		INT=NULL,
@OrderNote						NVARCHAR(MAX)=NULL,
@ShippingCompanyID				INT=NULL,
@ShippingPrice					DECIMAL(18,2)=NULL, 
@ShippingTaxRatio				FLOAT=NULL,
@DiscountRate					FLOAT=NULL,
@PriceBy						NVARCHAR(20)='saleprice',
@CurrencyID						INT=1,
@CurrencyIDToChange				INT=NULL,
@ExchangePrice					DECIMAL(18,2)=NULL,
@ExchangePriceToChange			DECIMAL(18,2)=NULL,
@CartName						NVARCHAR(400)=NULL,
@Checked						BIT=NULL,
@VariationValueID				nvarchar(500)='',
@BonusTable  BonusTableType		READONLY,
@CartTime						INT=0,
@CartItems						NVARCHAR(Max)=NULL,
@CartIDs						NVARCHAR(Max)= '',
@UsePromotion					bit=0,
@IsItCartPromotion				bit=0,
@PromotionID					INT=0,
@ParrentProductVariationID		INT=0,
@PriceID						INT=0,
@DiscountType   				NVARCHAR(1)='A',
@PriceDecimal 					int=2,
@Islogin						int=1,
@ProductNote					nvarchar(250)='',
@CompanyID						int=null ,
@DiscountID						int=0 ,
@DeliveryDate					DATETIME=null,
@LicenceFormID					INT=0,
@ProductOptionIDS				nvarchar(50)='',
@LittleCart						int=0,
@IsBook							int=0,
@CartTimeValue				    INT=5, /* 10080, Toplam 1 hafta bekletiyor */
@TaxInRatio						int=1,
@OrderID						INT=0,
@UseGifts						bit=1,
@CartType						int=0, /* Eğer 0 ise sepettir , 1 ise tekliftir. */
@ExpiryPeriod					int=0,
@DepotID       					int=NULL,
@SpecialDiscount				FLOAT=0,
@UserAccountID					UNIQUEIDENTIFIER='00000000-0000-0000-0000-000000000000',
@SpecialDiscount4				FLOAT=0,
@SpecialDiscount5				FLOAT=0,
@PromotionTypeID				int=0,
@DiscountedPrice				DECIMAL(18,6)=0,
@HasStock int=0,
@String nvarchar(max)='1',
@CouponValue					DECIMAL(18,6)=0,
@CouponChangeID					int=0,
@CouponRatio					DECIMAL(18,6)=0,
@CouponCode					NVARCHAR(250)='',
@CustomerAddressID			int=0,
@CustomerDiscount		decimal(18,2)=0,
@CustomerExtraDiscount	decimal(18,2)=0,	
@CustomerIncreaseRate	decimal(18,2)=1,	
@CustomerGroupDiscount	decimal(18,2)=0,	
@NoTax					bit=0,
@DiscountOption			Int=0,
@RegionID SMALLINT=0,
@ProductSQLType int=1,
@Active bit=1,
@ProductVariationIDS NVARCHAR(MAX)=null,
@CustomerDiscount1 DECIMAL(18, 2) = 0,
@CustomerDiscount2 DECIMAL(18, 2) = 0,
@CustomerDiscount3 DECIMAL(18, 2) = 0,
@ApplyDiscount bit=null,
@PlatformID int=1,
@FilterExpiry NVARCHAR(20) = '',
@PackageQuantity  int=0,
@UseCurrencyType nvarchar(5)='true',
@CurrencyPriceType nvarchar(5)='1',
@CartTotal DECIMAL(18, 2)=null OUTPUT,
@PaymentMethodID int=1,
@PosManagementRatioID INT=1,

/*ParamSQL Parametreleri*/

/*Company*/
@ParameterCompany int=NULL,
@CartLimit DECIMAL(18, 2)=null

/*ParamSQL Parametreleri*/

AS
DECLARE @SQL0a NVARCHAR(MAX)
	DECLARE @SQL0b NVARCHAR(MAX)
	DECLARE @SQL1 NVARCHAR(MAX)
	DECLARE @SQL1a NVARCHAR(MAX)
	DECLARE @SQL1b NVARCHAR(MAX)
	DECLARE @SQL2 NVARCHAR(MAX)
	DECLARE @SQL3 NVARCHAR(MAX)
	DECLARE @SQL4 NVARCHAR(MAX)
	DECLARE @SQL5 NVARCHAR(MAX)
	DECLARE @SQL9 NVARCHAR(MAX)
	DECLARE @SQL22 NVARCHAR(MAX)
	set @SQL1a=''
	set @SQL1b=''

	/* [SQLi] Güvenli DB adı (QUOTENAME), metin içine girecek DB adı ve dil kodu için tırnak kaçışı */
	DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
	IF @DBNameBare LIKE N'[[]%]' SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare,2,LEN(@DBNameBare)-2),N']]',N']')
	DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
	DECLARE @DBNameS NVARCHAR(600) = REPLACE(@DBName, N'''', N'''''')
	DECLARE @LanguageCodeS VARCHAR(10) = REPLACE(@LanguageCode, '''', '''''')

	/* [SQLi] @CartID tek sayı olarak kullanılan TranType'larda sayı olmalı (orijinalde bu TranType'ların çoğu
	   zaten int dönüşüm hatası veriyordu; 6/8'de bazı dallarda kontrolsüz metne ekleniyordu). */
	IF @Trantype IN (5,6,8,14,141,24) AND @CartID IS NOT NULL AND TRY_CONVERT(INT, @CartID) IS NULL
	BEGIN
		RAISERROR(N'Invalid parameter: CartID', 16, 1);
		RETURN;
	END
	/* [SQLi] TranType 9'da @CartID virgüllü ID listesi olarak "ID in (...)" içine giriyor: sadece rakam, virgül, boşluk, eksi. */
	IF @Trantype = 9 AND (@CartID COLLATE Latin1_General_BIN LIKE N'%[^0-9, -]%' OR @CartID LIKE N'%-[-]%')
	BEGIN
		RAISERROR(N'Invalid parameter: CartID', 16, 1);
		RETURN;
	END
	/* [SQLi] @PriceBy kolon adı olarak ekleniyor (Currency.<PriceBy>): sadece harf/rakam/alt çizgi. */
	IF @Trantype IN (5,24) AND @PriceBy COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
	BEGIN
		RAISERROR(N'Invalid parameter: PriceBy', 16, 1);
		RETURN;
	END
	/* [SQLi] @FilterExpiry INSERT içinde tırnaksız sayı olarak ekleniyor: sadece sayı karakterleri. */
	IF @Trantype IN (6,8) AND (@FilterExpiry COLLATE Latin1_General_BIN LIKE N'%[^0-9 .+-]%' OR @FilterExpiry LIKE N'%-[-]%')
	BEGIN
		RAISERROR(N'Invalid parameter: FilterExpiry', 16, 1);
		RETURN;
	END

	

/* ParamSQL bloğu (TranType 6, 8, 14, 24, 34, 36): Bayi ayarlarını (DealerSettings), firma/müşteri parametrelerini,
   varsayılan para birimini ve müşteri grubunu okur; indirim seçeneğine göre (@DiscountOption) indirim koşul
   metinlerini (@DiscountOptionString) hazırlar. Bu metinler sabit; kullanıcı girdisi içermiyor.
   GEREKSİZ: TranType 34 ve 36 sadece bu bloğu çalıştırır, hiçbir sonuç döndürmez. */
if @Trantype=6 or @Trantype=8 or @Trantype=14 or @Trantype=24 or @Trantype=34 or @Trantype=36
	Begin

	/*ParamSQL Parametreler*/

				


	DECLARE
@ParameterOrder int=null,
@ParameterSoftware int=null,
@ParameterAdmin bigint=null,
@CustomerDiscountID int=null,
@CartAdmin int=null,
@ParameterCustomer int=null,
@MaximumOrderQuantity int=null,
@PaymentType int=null,
@ParameterProduct int=null,
@DefaultCurrencyID int=null,
@CustomerGroupIDParam int=null,
@VariationShow int=null


	/*ParamSQL BEGIN*/
	/*Parametreler Gönderildikten sonra silinebilir*/

		Declare @ParamSql as nvarchar(max)
		set @ParamSql= 	'USE ' + @DBNameQ + ';
		select @ParameterOrder=ParameterOrder,@ParameterAdmin=ParameterAdmin,@MaximumOrderQuantity=MaximumOrderQuantity,@VariationShow=VariationShow,@TaxInRatio=TaxInRatio from DealerSettings
		select @ParameterSoftware=company.ParameterSoftware,@CustomerDiscountID=Company.CustomerDiscountID,@NoTax=isnull(CustomerGroup.NoTax,isnull(Company.NoTax,0)) from company
		inner join Customergroup on Company.CustomergroupID=CustomerGroup.CustomerGroupID
		where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + '''

		select @CartAdmin=isnull(CartAdmin,0),@ParameterCustomer=ParameterCustomer from Customer where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

		select top 1 @PaymentType=PaymentType from cartdetail where customerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

		select @ParameterProduct=ParameterProduct from Product where ProductID='''+ CAST(isnull(@ProductID,0) AS NVARCHAR(50)) +'''

		select @DefaultCurrencyID=CurrencyID from currency where DefaultCurrency=1

		'
		if @CustomerGroupID is null
		set @ParamSql+='select @CustomerGroupIDParam=CustomerGroupID from CustomerGroup where isDefault=1'



		DECLARE @retval1 int, @retval2 int, @retval3 int, @retval4 int,@retval5 bigint,  @retval6 int, @retval7 int,@retval8 int, @retval9 int,@retval11 int,@retval12 int,@retval13 int,@retval14 int,@retval15 int
		EXEC sp_executesql @ParamSql, 
		N'@ParameterOrder int OUTPUT,
		@ParameterSoftware int OUTPUT,
		@CustomerDiscountID int OUTPUT,
		@CartAdmin int OUTPUT,
		@ParameterAdmin bigint OUTPUT,
		@ParameterCustomer int OUTPUT,
		@MaximumOrderQuantity int OUTPUT,
		@PaymentType int OUTPUT,
		@ParameterProduct int OUTPUT,
		@DefaultCurrencyID int OUTPUT,
		@CustomerGroupIDParam int OUTPUT,
		@VariationShow int OUTPUT,
		@TaxInRatio int OUTPUT,
		@NoTax int OUTPUT
		',
		@ParameterOrder=@Retval1 OUTPUT,
		@ParameterSoftware=@Retval2 OUTPUT,
		@CustomerDiscountID=@Retval3 OUTPUT,
		@CartAdmin=@retval4 OUTPUT,
		@ParameterAdmin=@retval5 OUTPUT,
		@ParameterCustomer=@retval6 OUTPUT,
		@MaximumOrderQuantity=@retval7 OUTPUT,
		@PaymentType=@retval8 OUTPUT,
		@ParameterProduct=@retval9 OUTPUT,
		@DefaultCurrencyID=@retval11 OUTPUT,
		@CustomerGroupIDParam=@retval12 OUTPUT,
		@VariationShow=@retval13 OUTPUT,
		@TaxInRatio=@retval14 OUTPUT,
		@NoTax=@Retval15  OUTPUT;
		
		set @ParameterOrder=ISNULL(@Retval1,0)
		set @ParameterSoftware=ISNULL(@Retval2,0)
		set @CustomerDiscountID=ISNULL(@Retval3,0)
		set @CartAdmin=ISNULL(@retval4,0)
		set @ParameterAdmin=ISNULL(@retval5,0)
		set @ParameterCustomer=ISNULL(@retval6,0)
		set @MaximumOrderQuantity=ISNULL(@retval7,0)		
		set @PaymentType=ISNULL(@retval8,0)
		set @ParameterProduct=ISNULL(@retval9,0)
		set @DefaultCurrencyID=ISNULL(@retval11,0)
		set @VariationShow=ISNULL(@retval13,0)
		set @TaxInRatio=isnull(@Retval14,0)
		set @NoTax=isnull(@Retval15,0)

		if @CustomerGroupID is null
		set @CustomerGroupID=ISNULL(@retval12,1)

		DECLARE @DiscountOptionString NVARCHAR(max)
		DECLARE @DiscountOptionString13 NVARCHAR(600) /* Discount 13 için ayrı yaptım */
		set @DiscountOptionString=' '
		set @DiscountOptionString13=''
		if  @ParameterAdmin&power(2,29)=  POWER(2,29)
		Begin
		set @DiscountOptionString= '  isnull(CompanyBrandProduct.ParameterID,0)&1<>1 or  ' /* False yaprak ürün bazındaki kampyalar pasif oluyor */
		End
		/* Sabit Fiyat indirimi kullanma */

		/* Ürün kartında Sabit fiyat, indirim oranı ve diğer indirimler aktif olsun*/
		if CAST(@DiscountOption AS NVARCHAR)=0
		Begin
		set @DiscountOptionString = '   ((ISNULL(Price.PriceValue,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or  isnull(Price.CompanyID,0)>0)  '
		set @DiscountOptionString13 = ' not '
		End
		else if CAST(@DiscountOption AS NVARCHAR)=1
		Begin
		set @DiscountOptionString=' 1<>1  ' 
		End
		else if CAST(@DiscountOption AS NVARCHAR)=2 and @ParameterSoftware<>0
		Begin
		set @DiscountOptionString = 'isnull(Discount.Discount1,0)=0  '
		End
		else if CAST(@DiscountOption AS NVARCHAR)=3 /* Y3k Price Ratio indirimlerinde diğer iskontolarda çalışsın istiyor.*/
		Begin
		set @DiscountOptionString = ' isnull(Price.PriceRatio,0)=0   '

		End
		else if CAST(@DiscountOption AS NVARCHAR)=4 /* Aksay pricevalue ve  Price Ratio aynı anda girilince Privavalue, sadece priceRatio girilince PriceRatio çalışsın..*/
		Begin
		set @DiscountOptionString = ' ISNULL(Price.PriceValue, 0) > 0   '
		End
		else
		set @DiscountOptionString=' 1=1 '

		
		set @DiscountOptionString+=' or (ISNULL(CartDetail.PriceValue,0)>0 or 1<>1) '		

		If @ParameterCompany&1=1 
		Begin
		set @DiscountOptionString=' 1=1 ' /* True yaprak tüm discountlar 0 dönüyor İlgili firma Sabit Fiyat , Kampanya İndirminden Yararlanmasın */
		set @DiscountOptionString13 = ''
		End
	/*ParamSQL END*/
End
DECLARE @SQLURUN NVARCHAR(MAX)


/* TranType 2 : Üye girişi yapıldığında çerezdeki (misafir) sepeti müşteriye aktarır: müşterinin sepetinde aynı ürün
   varsa eskisini siler, Cart ve CartDetail kayıtlarını @CustomerID'ye taşır, fiyat ID'lerini müşteri grubuna göre
   günceller. Sonuç döndürmez. */
IF @Trantype=2 /* CustomerID Güncelleniyor Cookiedki id güncelleniyor - üye olmadan sepete atan B2C ler için geçerli */
BEGIN
SELECT @SQL1 ='USE ' + @DBNameQ + ';

IF('''+CAST(@CustomerID AS NVARCHAR(50))+'''<>'''+CAST(@CustomerCookieID AS NVARCHAR(50))+''')
begin
delete from cartdetail  where customerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''and productvariationID in (select productvariationID  from cartdetail where customerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+''')
end
 
UPDATE Cart SET CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' WHERE CustomerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+'''
UPDATE CartDetail SET CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' WHERE CustomerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+'''
update cartdetail set cartdetail.priceID=Price.PriceID FROM            CartDetail INNER JOIN
                         Price ON CartDetail.ProductVariationID = Price.ProductVariationID INNER JOIN
                         Customer ON Price.CustomerGroupID = Customer.CustomerGroupID
 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''  and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <=CartDetail.Quantity and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>=CartDetail.Quantity


'
exec (@SQL1)
END


/* TranType 5 : Eski sepet listesi: sepetteki ürünleri fiyat, kur, KDV, promosyon fiyatı ve toplamlarla listeler.
   @CartID doluysa kayıtlı sepetin (Cart) satırlarını ve adını döner. @UsePromotion=1 ise sepet promosyonlarını ve
   hediye ürünlerini ayrı sonuç kümeleri olarak döner. */
IF @Trantype=5
BEGIN

SELECT @SQL1 ='
 USE ' + @DBNameQ + '; 
 
declare @CustomerDiscount float=0
declare @NoTax bit=0
declare @CustomerGroupDiscount float=0
declare @CustomerGroupID int=0

'
SELECT @SQL1 +='
select @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))   ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@NoTax=isnull(CustomerGroup.NoTax,0) from  Customer with (nolock)
inner join Company with (nolock) on Company.CompanyCode=Customer.CustomerCode
inner join  CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID 
 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''

SELECT @SQL1 += 
	'
	
	SELECT *, cast(FixedPurchaseCount*UnitPrice*(TaxRatio)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  as UnitTaxPrice,cast(FixedPurchaseCount*Quantity*UnitPrice AS DECIMAL(18,2)) as SubTotalPrice, cast(FixedPurchaseCount*Quantity*UnitPrice*(TaxRatio)/100 AS DECIMAL(18,2))   as SubTaxPrice,
	cast(FixedPurchaseCount*Quantity*UnitPrice*(1+(TaxRatio)/100) AS DECIMAL(18,2)) as  TotalPrice
	 FROM (
	SELECT distinct Currency.CurrencyCode,isnull(Product.PackageQuantity,1) as PackageQuantity, iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))) as FixedPurchaseCount, Product.ManufacturerPartNumber,Product.ProductID,Product.ProductHeight*Product.ProductWidth*Product.ProductDepth*CartDetail.Quantity AS DimensionalWeight,  CartDetail.promotionID, CartDetail.IsItCartPromotion,
	Product.ByDesi,	Price.PriceID, 
	CartDetail.ExpiryDate,CartDetail.ID as CartID,  CartDetail.ProductVariationID,
	iif(@NoTax=1,0,Product.TaxRatio) as TaxRatio, Product.ProductDesi*CartDetail.Quantity AS ProductDesi,PackageLanguage.PackageName  as PackageName,
	Product.ProductCode,Product.ProductWeight,ProductVolume,Product.ProductWidth,Product.ProductHeight,Product.ProductDepth,
	CartDetail.Quantity,CartDetail.ProductNote,
	Price.PriceChangeID, ISNULL(Price.PriceValue,0) AS PriceValue,	CAST(ISNULL(Price.Price,0)*(Product.TaxRatio+100)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) AS NormalPrice,
ProductLanguage.ProductName + '' '' + isnull(dbo.FnVariationValuesCombined('''+CAST(@LanguageCodeS AS NVARCHAR(10))+''',ProductVariation.ProductVariationID),'''') as ProductName,Product.Sale,
	'
	
	SELECT @SQL1a ='''Product/StoreWideThumbnail/'' + Product.ImageUrl  as ImageUrl,  


CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.'+@PriceBy+'
 else CurrencyToChange.'+@PriceBy+'
END AS ExchangePrice,

CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.CurrencyToken
 else CurrencyToChange.CurrencyToken
END AS CurrencyTokenChanged,
  
  CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.CurrencyCode
 else CurrencyToChange.CurrencyCode
END AS CurrencyCodeChanged,

  CASE WHEN ISNULL(Language.CartCurrencyID,0) =0 THEN     

	
	 CAST(ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
	
		
ELSE

		 CAST((Currency.'+@PriceBy+' /CurrencyToChange.'+@PriceBy+' *ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))    

   
END AS ActualPrice,
                
'

SELECT @SQL1b ='
case ISNULL(tblPromotion.PromotionPrice,0)
When 0 then

CASE WHEN  ISNULL(Language.CartCurrencyID,0) =0  THEN  
 CASE
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.3000'') THEN
		CAST(ISNULL(iif(isnull(Price.PriceValue,0)=0,Price.Price,isnull(Price.PriceValue,0)),0)*((100-ISNULL(Price.PriceRatio,0))/100) * ( 1- ISNULL(@CustomerDiscount,0)/100) * ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  
   ELSE
	 	CAST(ISNULL(Price.Price,0)* ( 1- ISNULL(@CustomerDiscount,0)/100) * ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  
		end
ELSE
	CASE
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.3000'') THEN
	 
	  CAST(Currency.saleprice /CurrencyToChange.saleprice *ISNULL(iif(isnull(Price.PriceValue,0)=0,Price.Price,isnull(Price.PriceValue,0)),0)*((100-ISNULL(Price.PriceRatio,0))/100) * ( 1- ISNULL(@CustomerDiscount,0)/100)* ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
	  ELSE
	 	CAST(Currency.saleprice /CurrencyToChange.saleprice *ISNULL(Price.Price,0) * ( 1- ISNULL(@CustomerDiscount,0)/100)* ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
		end
END 
else tblPromotion.PromotionPrice 
END
AS UnitPrice,'



	SELECT @SQL2 =''
SELECT @SQL3 =''
	
SELECT @SQL3 +='	
	 StockTypeLanguage.Name AS StockTypeName
	
	FROM Currency  AS CurrencyToChange right JOIN
	Language with (nolock) ON CurrencyToChange.CurrencyID = Language.CartCurrencyID RIGHT OUTER JOIN
	Currency INNER JOIN
	Product with (nolock) ON Currency.CurrencyID = Product.CurrencyID
	LEFT JOIN PackageLanguage with (nolock) ON PackageLanguage.PackageID=Product.ProductID
	  INNER JOIN
	ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID ON Language.Code = ProductLanguage.LanguageCode LEFT OUTER JOIN
	ProductImages with (nolock) ON Product.ProductID=ProductImages.ProductID 	AND ProductImages.Active=1 AND ProductImages.UseAsThumbnail=1 LEFT OUTER JOIN
	StockTypeLanguage with (nolock) ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
	AND StockTypeLanguage.LanguageCode='''+@LanguageCodeS+''' LEFT OUTER JOIN
	CartDetail with (nolock) ON CartDetail.ProductID=Product.ProductID INNER JOIN 
	ProductVariation with (nolock) ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID LEFT OUTER JOIN
	Brand with (nolock) ON Product.BrandID=Brand.BrandID LEFT OUTER JOIN '

	SELECT @SQL4 =
	'Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID  LEFT JOIN 
	Price ON CartDetail.ProductVariationID=Price.ProductVariationID AND Price.CustomerGroupID=@CustomerGroupID
	
                    '
	IF @CartID IS NOT NULL and  @CartID<>0
	SET @SQL4+= ' INNER JOIN  Cart with (nolock) on Cart.ID=CartDetail.CartID '

	SET @SQL4+=
	' LEFT OUTER JOIN 	(SELECT    distinct Promotions.PromotionID, PromotionalGiftIDs.PromotionalGiftIDs, 
				CASE ISNULL(Promotions.PromotionTypeID,-1)    
			WHEN 1 THEN CAST(ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100*(100-ISNULL(Promotions.PromotionValue,0))/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
			WHEN 2 THEN CAST(ISNULL(Promotions.PromotionValue,0) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
			ELSE CAST((ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))    
		END
 AS PromotionPrice,
			 Promotions.PromotionValue,ProductVariation.ProductVariationID,
			ProductLanguage.ProductName,PromotionTypeID
FROM         CartDetail with (nolock) Right JOIN PromotionalProductIDs ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs
                        INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID
                        INNER JOIN PromotionalGiftIDs with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID
                        inner join Product with (nolock) on Product.ProductID = PromotionalGiftIDs.PromotionalGiftIDs
                        inner join ProductLanguage with (nolock) on ProductLanguage.ProductID = Product.ProductID and ProductLanguage.LanguageCode = '''+@LanguageCodeS+'''
                        inner join ProductVariation with (nolock) on ProductVariation.ProductID = Product.ProductID and ProductVariation.VariationID = 0
                        inner join Price with (nolock) on Price.ProductVariationID = ProductVariation.ProductVariationID
           WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2200'') and 200 > Promotions.PriceLimit
and  not Promotions.PromotionID in (            
(SELECT    Promotions.PromotionID
FROM         CartDetail with (nolock) Right JOIN PromotionalProductIDs with (nolock) ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs
                        INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID
                      
WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2200'') and 200 > Promotions.PriceLimit
and CartDetail.ProductID is null and ForcedGetAll=1)))  as tblPromotion  ON CartDetail.ProductVariationID=tblPromotion.ProductVariationID and not CartDetail.PromotionID<>0 '

	SET @SQL4+=' WHERE Product.Deleted=0  
	AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
	AND Language.Code='''+@LanguageCodeS+''''


				
		IF @CartID IS NOT NULL and  @CartID<>0
		SET @SQL4+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+' SELECT CartName FROM Cart with (nolock) WHERE ID='+CAST(@CartID AS NVARCHAR(50))+''
	ELSE
			SET @SQL4+=' AND   isnull(CartDetail.CartID,0)=0  '
	
	IF (ISNULL(@CartTime,0)=1)
		SET @SQL4+=' AND CartDetail.ExpiryDate > GETDATE() '
	
	SET @SQL4+='  ) as TblCart Order By ProductCode, ProductName'

SET @SQL5 = ' '
		if @UsePromotion =	1
		begin
			SET @SQL5 += ' 
			USE ' + @DBNameQ + '
		SELECT DISTINCT Promotions.PromotionID, CartDetail.ProductID ,Promotions.MinQuantityToBeTaken,PromotionValue, Promotions.PromotionTypeID
		FROM         CartDetail with (nolock) INNER JOIN
		ProductCategory with (nolock) ON CartDetail.ProductID = ProductCategory.ProductID AND CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' INNER JOIN
		Product with (nolock) ON CartDetail.ProductID = Product.ProductID
		INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
		INNER JOIN Price with (nolock) ON ProductVariation.ProductVariationID=Price.ProductVariationID
		 INNER JOIN
		Promotions with (nolock) ON CartDetail.PromotionID = Promotions.PromotionID LEFT OUTER JOIN
		Category with (nolock) ON ProductCategory.CategoryID = Category.CategoryID
		WHERE   ((Product.BrandID=Promotions.BrandID) or  (CartDetail.ProductID LIKE '''' + CAST(Promotions.PromotionalProductIDs AS nvarchar(MAX)) + ''%'') AND (ISNULL(Promotions.PromotionalProductIDs, '''') <> '''') or
		(Category.CategoryPath LIKE ''%'' + CAST(Promotions.CategoryID AS nvarchar(MAX)) + ''%'') AND (ISNULL(Promotions.CategoryID, 0) <> 0)
		)  and not Promotions.PromotionID is null              and (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2200'') and Price.Price > Promotions.PriceLimit    
  and 
  Promotions.MinQuantityToBeTaken<=(select  Sum(Quantity) from CartDetail with (nolock) where CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)<>0)
  and   not CartDetail.PromotionID in ( SELECT    Promotions.PromotionID  FROM         CartDetail with (nolock) right JOIN PromotionalProductIDs with (nolock) ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs                          INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID                          WHERE    CartDetail.ProductID is null and ForcedGetAll=1
)' 
SET @SQL5+='/* Alta taraf Sepet hediyelerini getiriyor */
SELECT DISTINCT Promotions.PriceLimit,(cast(Product.ProductID as nvarchar(max)) + cast(''@'' as nvarchar)+ cast(ProductVariation.ProductvariationID as nvarchar(max))+ cast(''@'' as nvarchar)+ cast(Promotions.PromotionID as nvarchar(max))) as IDs, ProductLanguage.ProductName, CAST(ISNULL(Price.Price,0) AS DECIMAL(18,2)) as Price ,Price.RetailPrice,Product.ImageUrl,Promotions.PromotionTypeID,Promotions.PromotionValue, Promotions.MinQuantityToBeTaken
FROM         PromotionalGiftIDs with (nolock) INNER JOIN
                      Promotions with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID INNER JOIN
                      Product with (nolock) ON PromotionalGiftIDs.PromotionalGiftIDs = Product.ProductID
					   INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
					   INNER JOIN Price with (nolock) ON ProductVariation.ProductVariationID=Price.ProductVariationID
					  INNER JOIN
					  ProductLanguage with (nolock) on ProductLanguage.ProductID=Product.ProductID AND ProductLanguage.LanguageCode='''+@LanguageCodeS+'''
                      INNER JOIN
                         CartDetail with (nolock) INNER JOIN
                         Customer with (nolock) ON Customer.CustomerID = CartDetail.CustomerID INNER JOIN
                         CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID ON 
                         Price.CustomerGroupID = CustomerGroup.CustomerGroupID
                      where  (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2200'') and PromotionCategoryID = 0 and CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' and  Promotions.MinQuantityToBeTaken<=(select  Sum(Quantity) from CartDetail where CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)=0)
                      and CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' order by Price

					  select top 1 * from Promotions with (nolock) where  (Promotions.Active = 1) AND (Promotions.Deleted = 0) /* Burasını sepete bazında indirim için */ 
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2200'') and PromotionCategoryID = 0 and    PromotionCategoryID=0

                      '
	
		end
	
	exec (@SQL1+@SQL1a+@SQL1b+@SQL2+@SQL3+@SQL4+@SQL5)
	/* select @SQL1+@SQL1a+@SQL1b+@SQL2+@SQL3+@SQL4+@SQL5 */
	END /* buffer kaldırıldı 20.10.2015 (Ersin) */

/* Kullanılıyor */
/* TranType 6 : Sepete ürün ekler. Stok (@HasStock 1/3), daha önce eklenmiş mi (@HasStock 4), firmaya özel peşin/vadeli
                kontrolleri yapılır; varyasyon ve adete göre fiyat (PriceID) bulunur; aynı ürün varsa adet artırılır,
                yoksa yeni satır eklenir. Kategori/marka promosyonu (tip 3) varsa hediye satırı eklenir.
                Sonuç: ErrorCode/Error (0 = başarılı).
   TranType 8 : Sepet satırının (@CartID = CartDetail.ID) adedini günceller; paket adedi ve stok kontrol edilir.
                Sonuç: ErrorCode/Error. */
	 IF @Trantype=6 or @Trantype=8
BEGIN
		if @UserAccountID is null
		set @UserAccountID	= '00000000-0000-0000-0000-000000000000'
/* set @RegionID=ISNULL(@RegionID,0) */
/* tudem yaptığımız özel raporda Region bazında görmek istemiş. Ancak Eurobump regiona göre farklı fiyat vrediği için çakıştı. Oyüzden bu kontolu koydum.*/
	IF @DBName='b2btudem'
		set @RegionID=NULL

SET @PriceID = ISNULL(@PriceID,0)


DECLARE @Counter int
DECLARE @value1 as nvarchar(20)
DECLARE @value2 as nvarchar(20)
DECLARE @value3 as nvarchar(20)
DECLARE @value4 as nvarchar(20)
DECLARE @value5 as nvarchar(20)
DECLARE @SqlString as nvarchar(500)=''
DECLARE @StrCounter as nvarchar(500)=''


	
	SET @SQL1=' use '+@DBNameQ+';

	
				Declare @ErrorCode nvarchar(200)
				DECLARE @ProductVariationID INT 
				 SET @ProductVariationID='+CAST(@ProductVariationID AS NVARCHAR)+' '


				  IF (@HasStock=1) /* Ferit Ekledi */
					 begin
						/* Depoya Göre Sepet Ekleme */
						 if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from stock with (nolock)
							 Left join
(select sum(CartDetail.Quantity) as CartQuantity,ProductID from CartDetail with (nolock) where customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+'
			  group by CartDetail.ProductID
			  ) as tbl on stock.ProductID = tbl.ProductID
							where stock.ProductID='+CAST(@ProductID AS NVARCHAR)+' and depotID='+CAST(@DepotID AS NVARCHAR)+'
							 and (   StockNumber-isnull(StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
							 end
						 else
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from Product with (nolock) 
							 Left join
(select sum(CartDetail.Quantity) as CartQuantity,ProductID from CartDetail with (nolock) where  customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+'
			  group by CartDetail.ProductID ) as tbl on Product.ProductID = tbl.ProductID
							where Product.ProductID='+CAST(@ProductID AS NVARCHAR)+' 
							 and (   Product.StockNumber-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
				end /* Emrah bu end i aşağıya aldım */
					 SET @SQL1+='
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
	FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
	WHERE        (Code = ''CartNoStock'') AND (LanguageCode = '''+@LanguageCodeS+''')
					 return
					 End
					 '
				/* end : Emrah DEğiştirdi (if not exist den sonra dönen değere göre begin - end çalışması için bu end i buraya aldım) */
					 END

				 IF (@HasStock=3)
					 begin
						/* Depoya Göre Sepet Ekleme */
						 if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from stock with (nolock) where ProductID='+CAST(@ProductID AS NVARCHAR)+' and depotID='+CAST(@DepotID AS NVARCHAR)+'
							 and (   StockNumber-isnull(StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
							 end
						 else
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from ProductVariation with (nolock) where ProductID='+CAST(@ProductID AS NVARCHAR)+' 
							 and (   ProductVariation.StockNumber-isnull(ProductVariation.StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
							 end
					 SET @SQL1+='
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
	FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
	WHERE        (Code = ''CartQuantityBiggerThenStock'') AND (LanguageCode = '''+@LanguageCodeS+''')
					 return
					 End
					 '
					 END
					 /* Eğer sepete daha önce ürün atıldıysa uyarı çıkartıyor */
				if (@HasStock=4)
					BEGIN
					IF @ProductVariationID<>0
					BEGIN
						SET @SQL1+=' 
							if 	exists(SELECT  TOP 1 productID FROM CartDetail WHERE customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' AND ProductID='+CAST(@ProductVariationID AS NVARCHAR)+'	'
							
							if not @DepotID is null
							Set @SQL1+='  and depotID='+CAST(@DepotID AS NVARCHAR)+' '
							IF (ISNULL(@CartTime,0)=1)
							SET @SQL1+=' AND CartDetail.ExpiryDate > GETDATE() '

							set @SQL1+=')'
					END
					ELSE
					BEGIN
						SET @SQL1+='
							if 	exists(SELECT  TOP 1 productID FROM CartDetail WHERE customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' AND ProductID='+CAST(@ProductID AS NVARCHAR)+''
							if not @DepotID is null
							Set @SQL1+='  and depotID='+CAST(@DepotID AS NVARCHAR)+' '
							IF (ISNULL(@CartTime,0)=1)
							SET @SQL1+=' AND CartDetail.ExpiryDate > GETDATE() '

							set @SQL1+=')'
					END
					 SET @SQL1+='
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = ''CartAlreadyStock'') AND (LanguageCode = '''+@LanguageCodeS+''')
						return
					End
					 '


					END
/* saygili için yapıldı. Eğer sepette pesin ödemeli ürün varsa vadeli ürün atamıyor. yada tam tersi. */
if @Trantype!=8
begin


if @DBName='b2bsaygili'
begin
set @SQL1+='
if  exists (select top 1 PaymentType from CartDetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''')
begin
	if '''+cast(@PaymentType as nvarchar(50))+'''<>'''+CAST(@FilterExpiry AS NVARCHAR(50))+'''
	begin
		if '''+CAST(@FilterExpiry AS NVARCHAR(50))+'''=''1''
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''CashPrice'') AND (LanguageCode = ''TR'')
		else
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''ExpiryPrice'') AND (LanguageCode = ''TR'')
		return
	end
end
'
end

/* ogretmenevde için yapıldı. Eğer Sepete Pesin ürün atıldıysa (ParameterProduct=0) pesin olmayan ürün atılmasına izin vermiyor. Uyarı çıkıyor */
if @DBName='b2bogretmenevde'
begin
set @SQL1+=' 
Declare @CartDetailCartType int
set @CartDetailCartType = (select top 1 ParameterProduct from Cartdetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''')
	if @CartDetailCartType <>'''+CAST(@ParameterProduct AS NVARCHAR(50))+'''
	begin
		if '''+CAST(@ParameterProduct AS NVARCHAR(50))+'''=''0''
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''CashPrice'') AND (LanguageCode = ''TR'')
		else 
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''ExpiryPrice'') AND (LanguageCode = ''TR'')
		return
	end
'
end
end
	if isnull(@VariationValueID,'')<>''
	Begin
	Set  @Counter= len(@VariationValueID) - len(replace(@VariationValueID, ',', ''))



if @Counter=0
set @value1=@VariationValueID
else
set @value1 =(SELECT SUBSTRING(@VariationValueID, 0,  CHARINDEX(',',@VariationValueID ) ))


if not @value1 is null
set @SqlString+=' and ProductVariation.VariationValueID1=' + @value1


if @Counter>=1
Begin
set @Value2=(SELECT SUBSTRING(replace(@VariationValueID,@value1+',',''), 0,1000))
if (CHARINDEX(',',@Value2 ))<>''
set @value2 =(SELECT SUBSTRING(@Value2, 0,  CHARINDEX(',',@Value2 ) ))
set @SqlString+=' and ProductVariation.VariationValueID2=' + @value2
End

if @Counter>=2
Begin

set @value3 =(SELECT SUBSTRING(replace(@VariationValueID,@value1+','+@value2+',',''), 0,1000))
if (CHARINDEX(',',@Value3 ))<>''
set @value3 =(SELECT SUBSTRING(@Value3, 0,  CHARINDEX(',',@Value3 ) ))


set @SqlString+=' and ProductVariation.VariationValueID3=' + @value3
End

if @Counter>=3
Begin
set @value4 =(SELECT SUBSTRING(replace(@VariationValueID,@value1+','+@value2+','+@value3+',',''), 0,1000))

if (CHARINDEX(',',@Value4 ))<>''
set @value4 =(SELECT SUBSTRING(@Value4, 0,  CHARINDEX(',',@Value4 ) ))



set @SqlString+=' and ProductVariation.VariationValueID4=' + @value4
End



set @strCounter=cast(@Counter+2 as nvarchar(500));


End	

if isnull(@ProductVariationID,0)=0
BegIN
	SELECT @SQL1 += 'SELECT top 1 @ProductVariationID=ProductVariationID  from       ProductVariation  with (nolock)
						WHERE (ProductVariation.Active = 1) AND ProductVariation.ProductID='+CAST(@ProductID AS NVARCHAR)+' 
						'
						/* [SQLi] @VariationValueID parçaları (@value1..4) tırnaksız sayı olarak ekleniyor: sadece sayı karakterleri. */
						IF EXISTS (SELECT 1 FROM (VALUES (@value1),(@value2),(@value3),(@value4)) AS V(X)
								   WHERE X COLLATE Latin1_General_BIN LIKE N'%[^0-9 .+-]%' OR X LIKE N'%-[-]%')
						BEGIN
							RAISERROR(N'Invalid parameter: VariationValueID', 16, 1);
							RETURN;
						END
						SELECT @SQL1 +=@SqlString
END			

/* Trantype=26==================================================== */

set @sql5 ='
declare @PriceID int
SET @PriceID='+ISNULL(CAST(@PriceID AS NVARCHAR),0)+'

'
/* Çağrı PriceID geldiği için Adet miktarını kontrol etmeden sepete ekleme yapıyordu. MaxQuantitiy verisine göre PriceID null yapılıyor. Böylece adet miktarı kontrolü yapılabiliyor. */
if @MaxQuantity>1
Set @PriceID=NULL
if isnull(@PriceID,0)=0
BEGIN
/* adet miktarına göre PriceID yi buluyor. */
select @SQL5 +='
declare @minquantity float=0
declare @maxquantity float=0
SELECT top 1 @PriceID=Price.PriceID FROM price with (nolock) WHERE productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND (price.customergroupID='+CAST(@CustomergroupID AS NVARCHAR(100))+' ) and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <='+CAST(@Quantity AS NVARCHAR(100))+' and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>='+CAST(@Quantity AS NVARCHAR(100))+'
and isnull(Price.CompanyID,0)=isnull((select top 1 CompanyID from Price with (nolock) where PriceID in (select PriceID from CartDetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and ProductID='+CAST(@ProductID AS NVARCHAR(100))+')),0)
'


select @SQL5 +='
if  isnull(@PriceID,0)=0
Begin
 
(SELECT      Code as ErrorCode, Replace(replace(Description,''@minquantity'',@minquantity),''@maxquantity'',@maxquantity) AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
WHERE        (Code = ''CartMinMax'') AND (LanguageCode = '''+@LanguageCodeS+'''))

Return
End


'
END
/* GEREKSİZ (eski PriceID / paket adedi kontrolü, yorumdaydı, çalışmıyor):
BEGIN
 select @SQL5 +=' 

declare @minquantity float=0
declare @maxquantity float=0
 (Maska bilgisayar ve osan iki farklı yapıda kullandığı için bu şekilde kontol ekledim)
if exists (select PriceID from Price where ProductID= '+CAST(@ProductID AS NVARCHAR(100))+' and PriceID='+CAST(@PriceID AS NVARCHAR(100))+' and (isnull(minQuantity,0)=0 or minQuantity=1) and (isnull(maxquantity,0)=0 or maxquantity=1) and multiPrice=1)
BEGIN

set @PriceID='+CAST(@PriceID AS NVARCHAR(100)) + '
END

ELSE
BEGIN

  (ART için yaptım ürün paket sayısı 10 adet var ise daha az sepete atılırsa kabul etmesin PriceID boş dönsün)
if  exists(  select 1 as ok from product where ProductID='+CAST(@ProductID AS NVARCHAR(100))+' and ( isnull(Packagequantity,1)<='+CAST(@Quantity AS NVARCHAR(100))+' or  Packagequantity<=iif(isnull(Product.FixedPurchasecount,0)=0,1,Product.FixedPurchasecount)*'+CAST(@Quantity AS NVARCHAR(100))+')
)
BEGIN

'
if not @RegionID  is null  (Demeki bölgesel indirim uygulanıyor tudem tedariktede aylastuda da region var )
select @SQL5 +='
SELECT top 1 @PriceID=Price.PriceID FROM price WHERE productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND (price.customergroupID='+CAST(@CustomergroupID AS NVARCHAR(100))+' and (RegionID='+CAST(@RegionID AS NVARCHAR(100))   +' or ISNULL(CompanyID,'+CAST(ISNULL(@CompanyID,0) AS NVARCHAR(100))+')= '+CAST(ISNULL(@CompanyID,0) AS NVARCHAR(100))+' )) and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <='+CAST(@Quantity AS NVARCHAR(100))+' and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>='+CAST(@Quantity AS NVARCHAR(100))  +' order by ISNULL(CompanyID,1000000),RegionID,customergroupID desc
'
else
adet miktarına göre PriceID yi buluyor. 
select @SQL5 +='
SELECT top 1 @PriceID=Price.PriceID FROM price WHERE productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND (price.customergroupID='+CAST(@CustomergroupID AS NVARCHAR(100))+' ) and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <='+CAST(@Quantity AS NVARCHAR(100))+' and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>='+CAST(@Quantity AS NVARCHAR(100))  

select @SQL5 +='
if  isnull(@PriceID,0)=0
Begin
 
(SELECT      Code as ErrorCode, Replace(replace(Description,''@minquantity'',@minquantity),''@maxquantity'',@maxquantity) AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages
WHERE        (Code = ''CartMinMax'') AND (LanguageCode = '''+@LanguageCodeS+'''))

Return
End

END
ELSE
		BEGIN

		(SELECT        Code as ErrorCode, replace(Description,''@PackageQuantity'',(
		select Packagequantity FROM product
            WHERE ProductID = '+CAST(@ProductID AS NVARCHAR(100))+')) AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages
WHERE        (Code = ''CartPackageQuantity'') AND (LanguageCode = '''+@LanguageCodeS+'''))


			RETURN
			END
End


'

END
*/

/* ==================================================== */
	set @SpecialDiscount4=iif(CAST(@SpecialDiscount4 AS float)>100,'100',CAST(@SpecialDiscount4 AS NVARCHAR))
	set @SpecialDiscount5=iif(CAST(@SpecialDiscount5 AS float)>100,'100',CAST(@SpecialDiscount5 AS NVARCHAR))
		SET @SQL22='
			
		declare @CartRowCount int=0
		
		
		
		/* sincanlı sepetteki ürünleri silinmiş dedi diye kapattım şimdilik
		if ('+ CAST(@Quantity AS NVARCHAR) +'  = 0)
		Begin
			
			delete from CartDetail 
			WHERE CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			AND CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+' AND CartDetail.ProductVariationID=@ProductVariationID
		
			select 0
			return
		End*/

		delete from CartDetail where CartTime=1 and ExpiryDate<=GETDATE() 
		/*update CartDetail set CartDetail.ExpiryDate=DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()) WHERE CartTime=1  and CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''*/
		DELETE FROM	CartDetail where ParrentProductVariationID=@ProductVariationID and isnull(PromotionID,0)<>0 and IsItCartPromotion = 1 and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(MAx))+''''	

		/* if CAST(isnull(@PromotionID,0) AS NVARCHAR)<>0 */
		/* SET @SQL22+=' Update CartDetail set  PromotionID= '+CAST(isnull(@PromotionID,0) AS NVARCHAR)+' WHERE CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)=0	AND ProductID='+CAST(@ProductID AS NVARCHAR) */
		
			IF @Trantype=8
			BEGIN
			SET @SQL22+='

			DECLARE @PackageQuantity decimal(18,2)
			DECLARE @ErrorType int=0

		select @PackageQuantity=iif(Product.HasStock=0,1,iif(isnull(Product.PackageQuantity,1)=0,1,Product.PackageQuantity)) FROM         CartDetail with (nolock) INNER JOIN
		ProductVariation with (nolock) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
		Product with (nolock) ON Product.ProductID = ProductVariation.ProductID
		WHERE     CartDetail.ID = '+ CAST(@CartID AS NVARCHAR) +'

		
		if (('+ CAST(@Quantity AS NVARCHAR) +'  % @PackageQuantity >0.0)and @PackageQuantity <>1.0)
		Begin
			set @ErrorType=1
		End
		else
		Begin
			DECLARE @RowsChanged INT
			UPDATE CartDetail
			SET Quantity='+ CAST(@Quantity AS NVARCHAR) +',
			PriceID=@PriceID
			FROM         CartDetail with (nolock) INNER JOIN
			ProductVariation with (nolock) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
			Product with (nolock) ON Product.ProductID = ProductVariation.ProductID '
						/* Depot Gizleme */
			IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
			begin
				SET @SQL22+= 'INNER JOIN (select Stock.ProductID, '
				
				IF @DBName='b2bsimkon'
					SET @SQL22+= 'sum(isnull(StockNumber,0)) as StockNumber,sum(isnull(StockNumberBuffer,0)) as StockNumberBuffer,Stock.ProductVariationID  '
				ELSE
					SET @SQL22+= 'StockNumber,StockNumberBuffer  '
				
				SET @SQL22+= 'from Stock with (nolock)
							 inner join Depot with (nolock) on stock.depotID=Depot.DepotID and Depot.Active=1 and isnull(Depot.ParameterDepot,0)&2!=2'
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
					BEGIN
						SET @SQL22+= 'LEFT JOIN CompanyBrand with (nolock) ON CompanyBrand.DepotID=Stock.DepotID	AND CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
					
						IF @UserAccountID='00000000-0000-0000-0000-000000000000' or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)		
							SET @SQL22+= '  WHERE CompanyBrand.DepotID IS NULL '
					
						SET @SQL22+= ' GROUP BY Stock.ProductVariationID,Stock.ProductID,StockNumber,StockNumberBuffer '
					END	 
				IF @DBName='b2bsimkon'
					SET @SQL22+= ' ) as tblStock on tblStock.ProductVariationID=ProductVariation.ProductVariationID '
				ELSE
					SET @SQL22+= ' ) as tblStock on tblStock.ProductID=Product.ProductID '
					
			end
			SET @SQL22+='
			WHERE     CartDetail.ID = '+ CAST(@CartID AS NVARCHAR) +' and '
			
			IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
				SET @SQL22+= '( Product.HasStock=0 or tblStock.StockNumber-isnull(tblStock.StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +')'
			ELSE
				SET @SQL22+= '( Product.HasStock=0 or ProductVariation.StockNumber-isnull(ProductVariation.StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +')'
				
			  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)

			SET @SQL22+='
			set @RowsChanged = (SELECT @@rowcount AS ''RowsChanged'')

			if  (@RowsChanged=0)
				set @ErrorType=2
			else
				SELECT 0 as ErrorCode,Null As Error
	
		End
		if @ErrorType<>0
					BEGIN

						SELECT        Code as ErrorCode, Description AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
WHERE        (Code = ''CartNoStock'') AND (LanguageCode = '''+@LanguageCodeS+''')


				
		END

			'
				

			
			END
		else IF @Trantype=6
		Begin
		if @PackageQuantity<>0
		BEGIN
			if cast(@Quantity as int)%cast(@PackageQuantity as int)  <>0
			begin
			/* select cast(@PackageQuantity as int),cast(@Quantity as int),cast(@PackageQuantity as int) % cast(@Quantity as int) */
				SELECT Code as ErrorCode, replace(Description,'@',CAST(@PackageQuantity as nvarchar(200))) AS Error FROM _TestShopproMain.dbo.BankGlobalMessages WHERE (Code = 'PackageQuantity') AND (LanguageCode = @LanguageCode)
				return
			end
		END

		IF  @CartID Is NULL SELECT @CartID=0

		

		
		SET @SQL22+= 
'			

 if exists( 
  select top 1 ProductVariation.ProductVariationID 
			from 	ProductVariation with (nolock) Left join 	CartDetail with (nolock) on  ProductVariation.ProductVariationID=CartDetail.ProductVariationID
			INNER JOIN  Product with (nolock) ON Product.ProductID = ProductVariation.ProductID '
			/* Depot Gizleme */
			IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
			begin
				SET @SQL22+= 'INNER JOIN (select Stock.ProductID, '
				
	
					SET @SQL22+= 'sum(isnull(StockNumber,0)) as StockNumber,sum(isnull(StockNumberBuffer,0)) as StockNumberBuffer,Stock.ProductVariationID  '
			
				
				SET @SQL22+= 'from Stock with (nolock)
							 inner join Depot with (nolock) on stock.depotID=Depot.DepotID and Depot.Active=1 and isnull(Depot.ParameterDepot,0)&2!=2'
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
					BEGIN
						SET @SQL22+= 'LEFT JOIN CompanyBrand with (nolock) ON CompanyBrand.DepotID=Stock.DepotID	AND CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
					
						IF @UserAccountID='00000000-0000-0000-0000-000000000000'	 or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)		
							SET @SQL22+= '  WHERE CompanyBrand.DepotID IS NULL '
					
				
					END	 
					SET @SQL22+= ' GROUP BY Stock.ProductVariationID,Stock.ProductID  '

				IF @DBName='b2bsimkon'
					SET @SQL22+= ' ) as tblStock on tblStock.ProductVariationID=ProductVariation.ProductVariationID '
				ELSE
					SET @SQL22+= ' ) as tblStock on tblStock.ProductID=Product.ProductID '
					
			end
		/* Depoya Göre Sepete Ekleme */

		if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
		SET @SQL22+= 'inner join stock with (nolock) on stock.productID=Product.ProductID and stock.depotID='+ CAST(isnull(@depotID,0) AS NVARCHAR)+' '

		SET @SQL22+= '
			 Left join (select sum(CartDetail.Quantity) as CartQuantity,ProductVariationID from CartDetail with (nolock) where 
			 (CartDetail.CartTime='+ CAST(isnull(@CartTime,0) AS NVARCHAR)+' and CartDetail.ExpiryDate>GETDATE()) AND CartDetail.ProductVariationID=@ProductVariationID '
			 /* Depoya Göre Sepete Ekleme */
			 if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			 SET @SQL22+= ' and cartdetail.depotID='+ CAST(isnull(@DepotID,0) AS NVARCHAR)+' '
			 SET @SQL22+= '
			  group by CartDetail.ProductVariationID 
			
  ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
  where   ProductVariation.ProductVariationID=@ProductVariationID '
  
  	/* Depo Gizleme */
	IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
	begin
	/* Depoya Göre Sepet ekleme */
		if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)
			begin
				SET @SQL22+= ' and ( Product.HasStock=0 or 1=1 or isnull(stock.StockNumber,0)-isnull(stock.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +') '
			end
		ELSE 
			begin
				SET @SQL22+= '  and ( Product.HasStock=0 or isnull(tblStock.StockNumber,0)-isnull(tblStock.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +') '
			end
	end
	else
	begin
 	IF    @CartID=0
	BEGIN

	/* Depoya göre sepete ekleme */
  	if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
	begin
		SET @SQL22+= '  and
  ( Product.HasStock=0 or 3=3 or isnull(stock.StockNumber,0)-isnull(stock.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +')
   '
   end
	else
	begin
	SET @SQL22+= '  and
  ( Product.HasStock=0 or isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +')
   '
   end
  END
  end
  if isnull(@MaximumOrderQuantity,0)>0
	set @SQL22+= '   and (cast(ISNULL(cast(tbl.CartQuantity as int), 0) + '+ CAST(@Quantity AS NVARCHAR) +' as int))<'+ CAST(@MaximumOrderQuantity AS NVARCHAR) +' '

   SET @SQL22+= ' 
  ) 
  BEGIN
  '




		SET @SQL22+=
		/* Burasını mal fazlası ve lesnevi promosiyon için kontol ekledim CAST(isnull(@PromotionID,0) AS NVARCHAR) */
		 'IF (' +  CAST(isnull(@PromotionTypeID,0) AS NVARCHAR) +' <>3  or ' +  CAST(isnull(@PromotionID,0) AS NVARCHAR) +' <>0)  and EXISTS(SELECT top 1 ID FROM CartDetail with (nolock) '
		 if(CAST(@DiscountID AS NVARCHAR)<>0)
		 begin 
		 	SET @SQL22+=
		 ' left join Discount with (nolock) on Discount.DiscountID=CartDetail.DiscountID '
		 end
 			 	SET @SQL22+=' WHERE  ' +  CAST(isnull(@PromotionID,0) AS NVARCHAR) +' = isnull(CartDetail.PromotionID,0) and PriceID=@PriceID and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(50))+''' AND ProductID='+ CAST(@ProductID AS NVARCHAR)+' and isnull(parrentProductVariationID,0)=0 AND ProductVariationID=@ProductVariationID and isnull(CartDetail.SpecialDiscount4,0)='+ CAST(isnull(@SpecialDiscount4,0) AS NVARCHAR)+' 	and isnull(CartDetail.SpecialDiscount5,0)='+ CAST(isnull(@SpecialDiscount5,0) AS NVARCHAR)+' 
		  '
		  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)

		  if(CAST(@DiscountID AS NVARCHAR)<>0)
		 begin 
		 	SET @SQL22+=  ' and Discount.DiscountID='+CAST(@DiscountID AS NVARCHAR)+'' 
			end
		 	SET @SQL22+=' AND CampaignID='+ CAST(@CampaignID AS NVARCHAR)+' AND CartID='+cast(@CartID as nvarchar)+''
			/* Depoya göre sepete ekleme */
			if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			SET @SQL22+='  and DepotID='+cast(@DepotID as nvarchar)+'  '

SET @SQL22+=')
		BEGIN

			UPDATE CartDetail 
			'
			 if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
			SET @SQL22+='SET CartDetail.Quantity='+CAST(@Quantity AS NVARCHAR)+','
			else
			SET @SQL22+='SET CartDetail.Quantity=CartDetail.Quantity+'+CAST(@Quantity AS NVARCHAR)+','

			SET @SQL22+= '
			
			CartDetail.SpecialDiscount4 =isnull('+ CAST(@SpecialDiscount4 AS NVARCHAR)+',CartDetail.SpecialDiscount4 ),
			CartDetail.SpecialDiscount5 =isnull('+ CAST(@SpecialDiscount5 AS NVARCHAR)+',CartDetail.SpecialDiscount5 ),
			CartDetail.CartTime ='+ CAST(isnull(@CartTime,0) AS NVARCHAR)+',
			CartDetail.ExpiryDate=DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()) ,
			PromotionID= '+CAST(isnull(@PromotionID,0) AS NVARCHAR)+',
			PriceID= @PriceID,
			IsItCartPromotion= ' + cast(@IsItCartPromotion as nvarchar(max)) + '
			from 	ProductVariation with (nolock) inner join 	CartDetail with (nolock) on  ProductVariation.ProductVariationID=CartDetail.ProductVariationID
			INNER JOIN  Product with (nolock) ON Product.ProductID = ProductVariation.ProductID
			 Left join (select sum(CartDetail.Quantity) as CartQuantity,ProductVariationID from CartDetail with (nolock) where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()  AND CartDetail.ProductVariationID=@ProductVariationID
			 group by CartDetail.ProductVariationID 
  ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
  
			WHERE CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			AND CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+' AND CartDetail.ProductVariationID=@ProductVariationID
			and (  Product.HasStock=0 or ProductVariation.StockNumber-isnull(ProductVariation.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +')

				'
			  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)
			/* Depoya göre sepete ekleme */
			if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			SET @SQL22+='  and CartDetail.DepotID='+cast(@DepotID as nvarchar)+'  '

			SET @SQL22+='
				set @CartRowCount=@@rowcount
				
			'

		SET @SQL22+=
		'END
		ELSE
		BEGIN '

		
	/* NOT (mantık): KDV oranı 1.18 (%18) sabit yazılmış; güncel KDV %20. Davranış korunmak için değiştirilmedi. */
	IF @TaxInRatio = 1 and @LanguageCode='TR' and @DiscountedPrice>0 
		set @DiscountedPrice = @DiscountedPrice/1.18

		DECLARE @retval float   
	DECLARE @ParmDefinition nvarchar(500);

	 SET @SQL22+= '

		 declare @Price decimal(18,6)
		 declare @TaxRatio decimal(18,6)
		 declare @TaxIn int
		 
		 select @TaxRatio=TaxRatio from Product with (nolock) where ProductID='+ CAST(@ProductID AS NVARCHAR) +'
		 select @TaxIn=TaxInRatio from DealerSettings with (nolock)'


		  SET @SQL22+= '
		  if @TaxIn<>0 and '+ CAST(@DiscountedPrice AS NVARCHAR(20))+'>0
		  begin                    
			set @Price=cast('+ CAST(@DiscountedPrice AS NVARCHAR(20))+'/((@TaxRatio + 100) / 100) as decimal(18,6))                 
			end'

/* Aksay için yapıldı. Sabit fiyat girdiğinde privevalue değeri gönderilsin.
			 SET @SQL22+= '
		 else if '+ CAST(@DiscountedPrice AS NVARCHAR(20))+'=0
		 begin
			if @TaxIn=0
			set @Price=(select cast(PriceValue/((@TaxRatio + 100) / 100) as decimal(18,6))  from price where priceID=@PriceID)
			else 
			set @Price=(select PriceValue from Price where priceID=@PriceID)
		 end'*/

		  SET @SQL22+= '
		 else
		 set @Price='+ CAST(@DiscountedPrice AS NVARCHAR(20))+'

			INSERT INTO CartDetail(CustomerAddressID,CustomerID, ProductID, ProductVariationID,VariationID, Quantity, PriceValue,SpecialDiscount4, SpecialDiscount5, CampaignID,ExpiryDate, CartTime,PromotionID, IsItCartPromotion, ParrentProductVariationID,PriceID,DiscountID,ProductOptionIDS,CartID,IsBook,ProductNote,CartType,UserAccountID,CompanyID,PaymentType,DepotID,ParameterProduct)
			VALUES('+ CAST(@CustomerAddressID AS NVARCHAR)+' ,'''+ CAST(@CustomerID AS NVARCHAR(50)) +''','+ CAST(@ProductID AS NVARCHAR) +',@ProductVariationID,'+ CAST(@VariationID AS NVARCHAR) +','+ CAST(@Quantity AS NVARCHAR) +',@Price,'+ CAST(@SpecialDiscount4 AS NVARCHAR) +','+ CAST(@SpecialDiscount5 AS NVARCHAR)+' ,'+ CAST(@CampaignID AS NVARCHAR) +',DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()),'+ CAST(isnull(@CartTime,0) AS NVARCHAR) +','+ CAST(isnull(@PromotionID,0) AS NVARCHAR) +', ' + cast(@IsItCartPromotion as nvarchar(max)) + ', ' + cast(@ParrentProductVariationID as nvarchar(max)) + ' , @PriceID , ' + cast(@DiscountID as nvarchar(max)) + ','''+REPLACE(cast(@ProductOptionIDS as nvarchar),'''','''''')+''','+CAST(@CartID AS NVARCHAR)+','+cast(@IsBook as nvarchar)+','''+ REPLACE(CAST(isnull(@ProductNote,'') AS NVARCHAR),'''','''''') +''','+cast(isnull(@CartType,0) as nvarchar)+','''+ CAST(@UserAccountID AS NVARCHAR(50)) +''','+ CAST(isnull(@CompanyID,0) AS NVARCHAR) +',iif('+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +'=1,'+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +','+ CAST(isnull(@FilterExpiry,0) AS NVARCHAR) +'),'+ isnull(CAST(@DepotID AS NVARCHAR),'NULL') +','+isnull(CAST(@ParameterProduct AS NVARCHAR),0) +')

			/*MASPAR Cartdetail e UserAccountID ve CompanyID verisi eklendi.*/

			set @CartRowCount=@@rowcount
		END	
			SELECT 0 as ErrorCode,Null As Error	
		END
		ELSE
		BEGIN

		SELECT        Code as ErrorCode, Description AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
WHERE        (Code = ''CartNoStock'') AND (LanguageCode = '''+@LanguageCodeS+''')


			RETURN
			END
		
		 '
		End
	/* NOT (mantık): Aşağıdaki promosyon sorgusunda bitiş tarihi boş promosyonlar için ISNULL(EndDate, '01.01.2002')
	   kullanılmış; bitiş tarihi olmayan promosyonlar hiç eşleşmez (diğer yerlerde 2200 kullanılıyor). */
	SET @SQL22+='
		
	
		
		declare @PromotionValue float
		declare @PromotionTypeID int
		declare @PromotionID int
		declare @MinQuantityToBeTaken float
		CREATE TABLE #TempCategoryIDs
		(    ID int
		)
		DECLARE @Names VARCHAR(8000)
						SELECT  @Names = COALESCE(@Names + '', '', '''') +  tbl.CategoryPath FROM 
		(select Category.CategoryPath from Category with (nolock) where CategoryID in (select CategoryID from ProductCategory with (nolock) where ProductCategory.ProductID='+ CAST(@ProductID AS NVARCHAR) +'))  as tbl;
		insert into #TempCategoryIDs                  
		select distinct ID from dbo.fnSplitter( @Names ) where ID<>0
		SELECT   distinct top 1  @PromotionID= Promotions.PromotionID, @MinQuantityToBeTaken=MinQuantityToBeTaken,      @PromotionValue=Promotions.PromotionValue ,@PromotionTypeID=PromotionTypeID   

		FROM         Promotions with (nolock) LEFT OUTER JOIN
						PromotionalGiftIDs with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID LEFT JOIN
						Product with (nolock) ON Product.ProductID = PromotionalGiftIDs.PromotionalGiftIDs
						LEFT JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
						LEFT JOIN Price with (nolock) ON Price.ProductVariationID=ProductVariation.ProductVariationID
		where ((( Promotions.PromotionID in (  select Promotions.PromotionID from Promotions with (nolock) where brandID=(select top 1 BrandID from Product with (nolock) where Product.ProductID='+ CAST(@ProductID AS NVARCHAR) +')   )
		) or Promotions.CategoryID in (   select * from #TempCategoryIDs) or ( Promotions.PromotionID in (  select PromotionalProductIDs.PromotionID from PromotionalProductIDs with (nolock) where PromotionalProductIDs='+ CAST(@ProductID AS NVARCHAR) +')))
								and                 Promotions.PromotionCategoryID<>0 and  (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2002'')  and  not Promotions.PromotionID in (              (SELECT    Promotions.PromotionID  FROM     PromotionalProductIDs with (nolock)                                            INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID                          WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.2002'')   and   (PromotionalProductIDs.PromotionalProductIDs =  '+ CAST(@ProductID AS NVARCHAR) +') and ForcedGetAll=1))) and Promotions.MinQuantityToBeTaken<=(select sum(Quantity) FROM	CartDetail where productID='+ CAST(@ProductID AS NVARCHAR) +' and isnull(PromotionID,0)=0 and IsItCartPromotion <> 1 and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(MAx))+''')	
		order by MinQuantityToBeTaken desc
		drop TABLE #TempCategoryIDs       

			if (isnull(@PromotionValue,0)>0 and @PromotionTypeID=3)
					Begin 
	



					
					INSERT INTO CartDetail(CustomerID, ProductID, ProductVariationID,  Quantity, SpecialDiscount4, PromotionID, IsItCartPromotion, PriceID, ParrentProductVariationID,ExpiryDate, CartTime,UserAccountID,CompanyID,PaymentType,DepotID,ParameterProduct)
			VALUES('''+ CAST(@CustomerID AS NVARCHAR(50)) +''','+ CAST(@ProductID AS NVARCHAR) +',@ProductVariationID,CAST('+CAST(@Quantity AS NVARCHAR(100))+'/@MinQuantityToBeTaken as INT)* @PromotionValue,100,@PromotionID, 1, @PriceID,@ProductVariationID,DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()),'+ CAST(isnull(@CartTime,0) AS NVARCHAR)+','''+ CAST(@UserAccountID AS NVARCHAR(50)) +''','+ CAST(isnull(@CompanyID,0) AS NVARCHAR) +',iif('+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +'=1,'+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +','+ CAST(isnull(@FilterExpiry,0) AS NVARCHAR) +'),'+ isnull(CAST(@DepotID AS NVARCHAR),'NULL') +','+isnull(CAST(@ParameterProduct AS NVARCHAR),'NULL') +')
					End
		/*MASPAR Cartdetail e UserAccountID ve CompanyID verisi eklendi.*/
		'
	/* print @SQL22 */

		
	exec(@SQL1+@SQL5+@SQL22)

	/* select @sqltest */
	/* select @SQL1 */
	/* select @SQL5 */
	/* select @SQL22 */
	/* select 	(@SQL1+@SQL5+@SQL22) */
	/* select @SQL22 */
	/* END */
END /* InsertCart */

/* Kullanılıyor */

/* TranType 9 : Müşterinin sepetini temizler. @CartID boşsa tüm Cart ve CartDetail kayıtları, doluysa sadece verilen
   ID'ler silinir. DİKKAT: Aynı ID listesi hem Cart.ID hem CartDetail.ID için kullanılıyor. */
IF @Trantype=9 /* Customer'a Ait cartı temizliyoruz */
BEGIN
	SET @SQL1='
		USE ' + @DBNameQ + '
	Delete From  Cart  WHERE
	 CustomerID='''+CAST(@CustomerID AS NVARCHAR(100))+''' '
	 
	 	 if @CartID<>''
	 SET @SQL1+='
	 AND ID in ('+
    REVERSE(
        STUFF(
            REVERSE(LTRIM(RTRIM(@CartID))), 
            1, 
            CASE WHEN SUBSTRING((REVERSE(LTRIM(RTRIM(@CartID)))), 1, 1) = ',' THEN 1 ELSE 0 END, 
            ''
        )
    )+') '

	SET @SQL1+='
	Delete From  CartDetail 
	 WHERE CustomerID='''+CAST(@CustomerID AS NVARCHAR(100))+''' '
	 
	 if @CartID<>''
	 SET @SQL1+='AND ID in ('+REVERSE(
        STUFF(
            REVERSE(LTRIM(RTRIM(@CartID))), 
            1, 
            CASE WHEN SUBSTRING((REVERSE(LTRIM(RTRIM(@CartID)))), 1, 1) = ',' THEN 1 ELSE 0 END, 
            ''
        )
    )+') '

	EXEC SP_EXECUTESQL @SQL1
	/* select @SQL1 */
END

/* TranType 14  : Sepet toplamını hesaplar (tüm indirimler, KDV, ödeme yöntemine göre marka oranı dahil).
                  @ApplyDiscount=1 ise toplam @CartTotal OUTPUT parametresiyle döner, değilse sonuç kümesi olarak.
                  @PosManagementRatioID doluysa POS taksit oranı ayrı sonuç kümesi olarak döner.
   TranType 141 : Sepetteki toplam ürün adedini döner (TotalCartCount).
   GEREKSİZ: TranType 141'de önce TranType 14'ün tüm sorgusu kuruluyor, sonra tamamen eziliyor. */
IF @Trantype=14 or @Trantype=141
BEGIN

		/* Maspar Sipariş esnasında Eğer Temsilci CartAdmin giriş yaptıysa tüm sepetin totalini alabilmesi için CartAdmin=1 yapılıyor. */
		if @CustomerID is null
				/* Tüm sepetleri görür */
				set @ParameterCustomer=POWER(2,8)
			




			SELECT @SQLURUN =''; 
			SELECT @SQL1 =''
			SELECT @SQL2 =''
			SET @CouponRatio =isnull(@CouponRatio,0)
			SELECT @SQLURUN +='
			USE ' + @DBNameQ + '; 
			'
			SELECT @SQLURUN +='

		  IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART


			DECLARE @CouponCode NVARCHAR(250)='''+REPLACE(isnull(CAST(@CouponCode AS NVARCHAR(250)),''),'''','''''') +'''
			DECLARE @CustomerDiscount float=0
			DECLARE @CustomerExtraDiscount float=0
			DECLARE @ParameterCompany int=0

			DECLARE @NoTax bit=0
			DECLARE @TaxFree bit=0
			DECLARE @CustomerGroupDiscount float=0
			DECLARE @CustomerGroupID int=0
			DECLARE @CurrencyID int = '+CAST(@CurrencyID AS NVARCHAR(2))+'
			DECLARE @TaxInRatio int =1 /*burası 1 olmalı herzman aman dikkat kdv dahil hesaplamalı*/
			DECLARE @CustomerIncreaseRate float=1
			DECLARE @Saleprice float
			DECLARE @CurrencyTokenChanged NVARCHAR(3)
			DECLARE @CurrencyCodeChanged NVARCHAR(3)
			IF @CurrencyID =-1 
			BEGIN
			SELECT TOP 1 @CurrencyID=CartCurrencyID from [language] where code='''+@LanguageCodeS+'''
			END
			ELSE IF @CurrencyID <>0 
			SELECT @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken, @CurrencyCodeChanged=CurrencyCode from Currency where CurrencyID=@CurrencyID
			set @NoTax='+cast(@NoTax as nvarchar)+'
			'

			
		IF @Islogin=1
				if @CompanyID <>0 
				set @SQLURUN += 	' 	SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0)) ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@ParameterCompany=ISNULL(ParameterCompany,0) from Company INNER JOIN CustomerGroup ON Company.CustomerGroupID = CustomerGroup.CustomerGroupID INNER JOIN customer ON Company.CompanyID = customer.CompanyID 
				  where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' and Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''
				  /* alt bayi durmunu dikkat et */

				else
				SELECT @SQLURUN +='
				SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=isnull(Customer.Discount,0) ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from Customer INNER JOIN CustomerGroup ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID 
				 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''
			ELSE
			SELECT @SQLURUN +='
			SELECT @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=0 ,@CustomerExtraDiscount=0 ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from CustomerGroup where CustomerGroup.isdefault=1'
			SELECT @SQLURUN +='

			 IF @NoTax=0
			 BEGIN
				IF @TaxInRatio=0
				BEGIN
					SET @NoTax=1
				END
			 END
			 ELSE
			 SET @TaxFree=1
			'

				
			SELECT @SQLURUN += 
		' 
				SELECT 
			   iIF(@TaxFree=1,0,Product.TaxRatio) as TaxRatio,
			   CartDetail.Quantity,
			'


			IF @CartID IS NOT NULL AND @CartID!=0 and @CartID!=-1
			BEGIN 
				SELECT @SQLURUN +=' isnull(Cart.CartName,'''') as CartName, '
			END
			BEGIN /* SORGU TÜRÜNE GÖRE FİELDLER AYARLANIYOR */
			
						SELECT @SQLURUN +='
						 iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as FixedPurchaseCount,
						 CASE @CurrencyID
						 when 0 then Currency.CurrencyToken
						 ELSE @CurrencyTokenChanged
						 END AS CurrencyTokenChanged,
						 CASE @CurrencyID
						 when 0 then Currency.CurrencyCode
						 ELSE @CurrencyCodeChanged
						 END AS CurrencyCodeChanged, 	
						 '
						
						SELECT @SQLURUN +='
						 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount1,0)) as Discount1,
						 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount2,0)) as Discount2,
						 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount3,0)) as Discount3,
						 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount4,0)) as Discount4,
						 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount5,0)) as Discount5,'
						 if @PaymentType=0
						 SELECT @SQLURUN +='
						 isnull(Discount.Discount6,0) as Discount6,'
						 else
						 SELECT @SQLURUN +='0 as Discount6,'

						 SELECT @SQLURUN +='
						 IIF(' + @DiscountOptionString + '  ,0,@CustomerDiscount+ ISNULL(Discount.AdditionalDiscount,0)) as Discount7, '

						 SELECT @SQLURUN +=' IIF( ' + @DiscountOptionString13 + @DiscountOptionString + ',0,cast(isnull(Price.PriceRatio,0) as decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) AS Discount13, '


						  SELECT @SQLURUN +='
						 IIF(' + @DiscountOptionString + '  ,0,@CustomerGroupDiscount) as Discount14,
						 IIF(' + @DiscountOptionString + '  ,0,@CustomerExtraDiscount) as Discount12,
						 CAST(ISNULL(cartdetail.SpecialDiscount4,0) as DECIMAL(18,2)) as SpecialDiscount4,
						 CAST(ISNULL(cartdetail.SpecialDiscount5,0) as DECIMAL(18,2)) as SpecialDiscount5,
						 CAST(ISNULL(cartdetail.SpecialDiscount6,0) as DECIMAL(18,2)) as SpecialDiscount6,
						  '
						
						SELECT @SQLURUN +='
						 IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount1,0))) as Discount8,
						 IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount2,0))) as Discount9,
						 IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,iif(company.ParameterCompany&power(2,9)=power(2,9),0,isnull(Company.CustomerDiscount3,0)))) as Discount10, '
						 
						 if @ParameterAdmin&power(CONVERT(bigint,2),31)=  power(CONVERT(bigint,2),31)
							 SELECT @SQLURUN +='
							 IIF(' + @DiscountOptionString + '  ,0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11, '
						 else
							 SELECT @SQLURUN +='
							 IIF(' + @DiscountOptionString + '  ,0,0) AS Discount11, '

						 SELECT @SQLURUN +='
						CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice),
						iif(@CurrencyID=0,1,Currency.saleprice /@Saleprice)*
						iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

						if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
						set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '
						SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
						@CustomerIncreaseRate)
						AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
						AS Price
						 '

			
			END

	
	

			
				 SELECT @SQLURUN +='	
						 ,ISNULL(Discount.CompanyID,0) as CompanyDiscountID,Brand.Ratio as BrandRatio,Brand.TransferRatio
						INTO #PROVACART
 						from
						Product WITH (NOLOCK) 
						INNER JOIN ProductLanguage ON Product.ProductID = ProductLanguage.ProductID AND ProductLanguage.LanguageCode='''+@LanguageCodeS+''' 
						LEFT JOIN Brand with (nolock) on Product.BrandID=Brand.BrandID
						INNER JOIN StockTypeLanguage ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
						AND StockTypeLanguage.LanguageCode='''+@LanguageCodeS+''' 
						INNER JOIN CartDetail ON CartDetail.ProductID=Product.ProductID 
						INNER JOIN ProductVariation ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID 
						LEFT JOIN (SELECT VariationCode as VariationCode1 ,variationvaluelanguage.Name as VariationDescription1,Variationvalue.VariationValueID from variationvalue
						INNER JOIN variationvaluelanguage on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 	)as tbl1 on tbl1.VariationvalueID=ProductVariation.VariationValueID1 
						LEFT JOIN (SELECT VariationCode as VariationCode2,variationvaluelanguage.Name as VariationDescription2,Variationvalue.VariationValueID from variationvalue
						INNER JOIN variationvaluelanguage on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 
						)as tbl2 on tbl2.VariationvalueID=ProductVariation.VariationValueID2
					 LEFT JOIN Customer ON CartDetail.CustomerID = Customer.CustomerID 
					 LEFT JOIN Company ON Company.CompanyID = Customer.CompanyID 
				 '
				 SELECT @SQLURUN +=' LEFT JOIN  CustomerAddress ON CartDetail.CustomerAddressID=CustomerAddress.CustomerAddressID '
				 IF @Islogin=1
				 SELECT @SQLURUN +=' INNER JOIN Price ON CartDetail.PriceID=Price.PriceID '
		 			 ELSE
				 SELECT @SQLURUN +=' INNER JOIN Price ON ProductVariation.ProductVariationID=Price.ProductVariationID '

				 SELECT @SQLURUN +='
				  INNER JOIN Currency  ON Currency.CurrencyID = iIF(Price.CurrencyID>0,Price.CurrencyID,Product.CurrencyID)
				  LEFT JOIN PackageLanguage on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
				  LEFT JOIN PackageLanguage as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+'''
				 
				   LEFT JOIN Discount ON ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL(Discount.ProductDiscountID, 0))

                           AND ISNULL(Product.ProductDiscountID2, 0) = IIF(ISNULL(Discount.ProductDiscountID, 0) <> 0, ISNULL(Discount.ProductDiscountID2, ISNULL(Product.ProductDiscountID2, 0)), ISNULL(Discount.ProductDiscountID2, 0))
						   '
						    IF @CompanyID<>0
						 SELECT @SQLURUN +=' and 
						 (ISNULL(Discount.CompanyID,0) = ' + CAST(@CompanyID AS NVARCHAR) + '
						 or 
						 Discount.CustomerDiscountID= Company.CustomerDiscountID )
						 '

				  SELECT @SQLURUN +=' LEFT OUTER JOIN Champaign ON Customer.CustomerChampaignID = Champaign.CustomerChampaignID AND Product.ProductChampaignID = Champaign.ProductChampaignID
 				  LEFT JOIN 
		 				(
		 					SELECT Sum(price) as OptionPrice,CartDetail.ID,CartDetail.ProductID From ProductOption
		 					LEFT JOIN CartDetail ON ProductOption.ProductID=CartDetail.ProductID AND '
							/* MASPAR Eğer CartAdmin ile login olunduysa CompanyID ye göre Select alınıyor. */
							/* Tüm sepetleri görür */
							if @ParameterCustomer&POWER(2,8)=POWER(2,8)
								SELECT @SQLURUN +='CartDetail.CompanyID='''+CAST(isnull(@CompanyID,0) AS NVARCHAR(50))+''' '
							else
								SELECT @SQLURUN +='CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' '
		 				
						SELECT @SQLURUN +='	Where ProductOption.VariationValueID in (
		 					SELECT ID From fnSplitter((CartDetail.ProductOptionIDS)))
		 					group by CartDetail.ProductID ,CartDetail.ID
		 				) as tbloption ON tbloption.ID=CartDetail.ID
		 			'
				 IF @CartID IS NOT NULL AND @CartID!=0 and @CartID!=-1
				 SET @SQLURUN+= ' INNER JOIN Cart on Cart.ID=CartDetail.CartID '
	
			


			if @ParameterAdmin&power(2,20)=  POWER(2,20) or   @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand as CompanyBrandProduct on Product.ProductID=CompanyBrandProduct.ProductID  '
						if CAST(@CompanyID AS NVARCHAR) <>'0'
							SELECT @SQLURUN += '  AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End

			if @ParameterAdmin&power(2,19)=  POWER(2,19) or @ParameterAdmin&power(CONVERT(bigint,2),31)=power(CONVERT(bigint,2),31)
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand on Product.BrandID=CompanyBrand.BrandID  '
						if CAST(@CompanyID AS NVARCHAR) <>'0'
							SELECT @SQLURUN += '  AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End
			


		

			SET @SQLURUN+=' WHERE isnull(CartDetail.Active,1)=1  and Product.Deleted=0 and Product.Active=1 AND '
			/* MASPAR Eğer CartAdmin ile giriş yapıldıysa CompanyID ye göre select yapılıyor. */
			/* Tüm sepetleri görür */
			if @ParameterCustomer&POWER(2,8)=POWER(2,8)
				SELECT @SQLURUN +='CartDetail.CompanyID='''+CAST(isnull(@CompanyID,0) AS NVARCHAR(50))+''' '
			else
				SELECT @SQLURUN +='CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' '
			IF @CartID IS NOT NULL AND @CartID<>0
				SET @SQLURUN+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+''
			ELSE
			SET @SQLURUN+=' AND isnull(CartDetail.CartID,0)=0 '
			IF (ISNULL(@CartTime,0)=1)
			SET @SQLURUN+=' AND CartDetail.ExpiryDate > GETDATE() '

			/* Ürün gizleme */
			if @ParameterAdmin&power(2,20)=  POWER(2,20)
				SELECT @SQLURUN+= '  and CompanyBrandProduct.CompanyBrandID is null '

			/* Marka Gizleme */
			if @ParameterAdmin&power(2,19)=  POWER(2,19)
					SELECT @SQLURUN+= '  and CompanyBrand.CompanyBrandID is null '


			SET @SQLURUN+=' 

			DELETE #PROVACART FROM #PROVACART   LEFT OUTER JOIN
			(
			SELECT 
			MAX(CompanyDiscountID) AS RowId
			FROM #PROVACART
			) AS KeepRows ON #PROVACART.CompanyDiscountID = KeepRows.RowId
			WHERE KeepRows.RowId IS NULL;


			
			'

	SET @SQLURUN+= '
			
			SELECT '
			
   /* SET @SQLURUN += 'IF OBJECT_ID(''tempdb..#TMPCART'') IS NOT NULL DROP TABLE #TMPCART */
			/* ' */
			if  @ApplyDiscount=1
			SET @SQLURUN+= '	@CartTotal= '

					SET @SQLURUN+= ' 
			SUM(
			cast(Quantity*FixedPurchaseCount* ((IIF(@NoTax = 1, 0, TaxRatio) + 100) / 100) *
			Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) '

			if @PaymentMethodID=1
				SET @SQLURUN +='* ((isnull(BrandRatio,0)+100)/100) '

			if @PaymentMethodID=2
				SET @SQLURUN +='* ((isnull(TransferRatio,0)+100)/100) '

				set	@SQLURUN +='
			 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) ) 
			'

			if (@ApplyDiscount is null)
			SET @SQLURUN+= ' as CartTotal ,CurrencyCodeChanged,CurrencyTokenChanged  '
			
			
			SET @SQLURUN+= ' FROM #PROVACART 
			GROUP BY CurrencyCodeChanged,CurrencyTokenChanged'



				select @SQLURUN+=' IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART '
					
if @Trantype=141
BEGIN
	set @SQLURUN='
	use '+@DBNameQ+'
	select isnull(sum(Quantity),0) as TotalCartCount from Cartdetail 
	inner join price on Price.PriceID=CartDetail.PriceID
	where Cartdetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(CartType,0)=0
	'
		IF (ISNULL(@CartTime,0)=1)
		SET @SQLURUN+=' AND CartDetail.ExpiryDate > GETDATE() '
END

		if @Trantype=14
		BEGIN
		if  @ApplyDiscount=1
		BEGIN
			SET @SQLURUN+= ' select @CartTotal=@CartTotal '
			
			EXEC SP_EXECUTESQL @SQLURUN,  N'@CartTotal DECIMAL(18,2) OUTPUT',  @CartTotal = @CartTotal  OUTPUT 
			/* select @SQLURUN */
		END
		ELSE

			exec (@SQLURUN)
			
			if @PosManagementRatioID is not null
			Begin
			DECLARE @SQLRatio NVARCHAR(MAX)

			SET @SQLRatio = 'Select CAST(PosManagementRatio.Ratio AS NVARCHAR)  as Ratio FROM '+@DBNameQ+'.dbo.PosManagement 
Inner join  _TestShopproMain.dbo.Bank on _TestShopproMain.dbo.Bank.BankID=PosManagement.BankID 
INNER JOIN '+@DBNameQ+'.dbo.PosManagementRatio  ON PosManagementRatio.PosManagementID = PosManagement.ID
	WHERE PosManagementRatio.ID='+CAST(@PosManagementRatioID AS NVARCHAR) 
			
			EXEC (@SQLRatio)
			End
			/* select @SQLURUN */
		/* select @PaymentType */
		END
		else if @Trantype=141
		BEGIN
			exec (@SQLURUN)
			/* select @SQLURUN */
		END
			
	END
/* Kullanılıyor */

/* TranType 24 : Sepet detay listesi (ana sepet ekranı): her satır için birim fiyat, indirimler (Discount1..14),
   ara toplam, KDV, genel toplam, stok, depo, varyasyon ve resim bilgilerini döner. Firma sepet limiti
   parametresi açıksa önce _FrontProcCart ile toplam hesaplanıp limit iskontosu (SpecialDiscount4) güncellenir.
   NOT: @DepotID NULL ise iç içe _FrontProcCart çağrısı metni NULL olur ve tüm sorgu NULL'a döner: hiçbir şey dönmez.
        Davranış korunmak için değiştirilmedi. */
IF @Trantype=24 
BEGIN
/*boş ise cari ödeme tipi set edildi.*/
if @PaymentMethodID is null
set @PaymentMethodID=3
/* select @ParamSql,@ParameterOrder */
			/* MASPAR Temsilci girişi yapıldığında CustomerID gelmeyecek. @CartAdmin=1 yaparak CompanyID ye göre sepeti gösterme yapılıyor. */
			if @CustomerID is null
				/* Tüm Sepetleri Görür */
				set @ParameterCustomer=POWER(2,8)



			SELECT @SQLURUN =''; 
			SET @CouponRatio =isnull(@CouponRatio,0)
			SELECT @SQLURUN +='
			USE ' + @DBNameQ + '; 
			'

		
				SELECT @SQLURUN +='
			IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART

			DECLARE @CouponCode NVARCHAR(250)='''+REPLACE(isnull(CAST(@CouponCode AS NVARCHAR(250)),''),'''','''''') +'''
			DECLARE @CustomerDiscount float=0
			DECLARE @CustomerExtraDiscount float=0
			DECLARE @ParameterCompany int=0
			DECLARE @NoTax bit=0
			DECLARE @TaxFree bit=0
			DECLARE @CustomerGroupDiscount float=0
			DECLARE @CustomerGroupID int=0
			DECLARE @CurrencyID int = '+CAST(@CurrencyID AS NVARCHAR(2))+'
			DECLARE @TaxInRatio int=' + CAST(@TaxInRatio AS NVARCHAR(2)) + '
			DECLARE @CustomerIncreaseRate float=1
			DECLARE @Saleprice float
			DECLARE @CurrencyTokenChanged NVARCHAR(3)
			DECLARE @CurrencyCodeChanged NVARCHAR(3)
			DECLARE @CustomerDiscount3 decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
			DECLARE @CartLimit decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
			IF @CurrencyID =-1 or @CurrencyID =0 
			SELECT TOP 1 @CurrencyID=CartCurrencyID from [language] where code='''+@LanguageCodeS+'''
			set @NoTax='+cast(@NoTax as nvarchar)+'
			
			SELECT @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken, @CurrencyCodeChanged=CurrencyCode from Currency  where CurrencyID=@CurrencyID
			'

			

			/* MASPAR Müşteri temsilcisi girişi olduğunda CustomerID null gelecek. CompanyID ye göre veri dönme */
			IF @Islogin=1
				if @CompanyID <>0 and not @CustomerID is null
				set @SQLURUN += 	' 	SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID,  @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))  ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@ParameterCompany=ISNULL(ParameterCompany,0),@CustomerDiscount3=Company.CustomerDiscount3,@CartLimit=CartLimit from Company with (nolock) INNER JOIN CustomerGroup with (nolock) ON Company.CustomerGroupID = CustomerGroup.CustomerGroupID INNER JOIN customer with (nolock) ON Company.CompanyID = customer.CompanyID 
				 where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' and Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''

				else if not @CustomerID is null
				SELECT @SQLURUN +='
				SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=isnull(Customer.Discount,0) ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from Customer with (nolock) INNER JOIN CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID 
				 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''
				else
				/* MASPAR CustomerID gelmiyorsa, yani temsilci ile giriş yaptıysa CompanyID ye göre bilgiler alınıyor. */
				SELECT @SQLURUN +=' 
				SELECT @CustomerIncreaseRate=	0,@CustomerGroupID=CustomerGroup.CustomerGroupID,  @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))  ,@CustomerExtraDiscount=isnull(Company.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@CustomerDiscount3=Company.CustomerDiscount3,@CartLimit=CartLimit from Company with (nolock) INNER JOIN CustomerGroup with (nolock) ON Company.CustomerGroupID = CustomerGroup.CustomerGroupID 
				 where Company.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
			ELSE
			SELECT @SQLURUN +='
			SELECT @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=0 ,@CustomerExtraDiscount=0 ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from CustomerGroup with (nolock) where CustomerGroup.isdefault=1'
			SELECT @SQLURUN +='

			 IF @NoTax=0
			 BEGIN
				IF @TaxInRatio=0
				BEGIN
					SET @NoTax=1
				END
			 END
			 ELSE
			 SET @TaxFree=1
			'

			
			DECLARE @ShopproMain nvarchar(100)
		set @ShopproMain=(SELECT db_name())

			DECLARE @CartDiscount  nvarchar(10)

		if @DBName='b2bHRS' or @DBName='b2bpanoto'
		BEGIN
			if @DBName='b2bHRS'
			set @CartDiscount='6.25'
			else if @DBName='b2bpanoto'
			set @CartDiscount='1'

			SELECT @SQLURUN +='			
		 /*Sipariş total fiyatı güncelliyor */
		 	declare @CartTotal1 decimal(18,2)
			if  @ParameterCompany&power(2,9)=power(2,9)
			BEGIN
			EXEC '+@ShopproMain+'.dbo.[_FrontProcCart] @DBNAME = '''+@DBNameS+''',@CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''', @ApplyDiscount =1, @LanguageCode='''+CAST(@LanguageCodeS AS NVARCHAR(50))+''',@Trantype=14, @CartTotal1 = @CartTotal1 OUTPUT;
			
			if @CartTotal1>=10000
				UPDATE Cartdetail SET SpecialDiscount4='+CAST(@CartDiscount AS NVARCHAR(10)) +' WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				else
				UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
 
			END
			Else
				UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			'
			END
		/* if @DBName<>'b2clensevi' */
SELECT @SQLURUN +='
						declare @CartTotal decimal(18,2)
						if  @ParameterCompany&power(2,9)=power(2,9)
						/*Sepet limit parametresi*/
						/*Eğer sepet toplam tutar sepet limitinden fazla ise iskonto yapıyor. Ödeme tipine göre indirim oluyor*/
						BEGIN
						exec '+@ShopproMain+'.dbo._FrontProcCart @DBName='''+@DBNameS+''',@Trantype=14,@ApplyDiscount =1,@CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''',@LanguageCode='''+CAST(@LanguageCodeS AS NVARCHAR(50))+''',@CustomerGroupID='+cast(@CustomerGroupID as nvarchar)+',@PriceBy='''+cast(@PriceBy as nvarchar(50))+''',@CurrencyID='+cast(@CurrencyID as nvarchar)+',@CurrencyIDToChange='+cast(isnull(@CurrencyIDToChange,0) as nvarchar)+',@CartTime='''+cast(ISNULL(@CartTime,1) as nvarchar(2))+''',@UsePromotion='+cast(isnull(@UsePromotion,0) as nvarchar)+',@DiscountOption='''+cast(@DiscountOption as nvarchar(10))+''',@PriceDecimal='''+cast(@PriceDecimal as nvarchar(3))+''',@CompanyID='+cast(isnull(@CompanyID,0) as nvarchar)+',@TaxInRatio='''+cast(@TaxInRatio as nvarchar(2))+''',@Islogin='+cast(@Islogin as nvarchar)+',@CustomerDiscount='+cast(isnull(@CustomerDiscount,0) as nvarchar)+',@CustomerExtraDiscount='+cast(isnull(@CustomerExtraDiscount,0) as nvarchar)+',@CustomerIncreaseRate='+cast(isnull(@CustomerIncreaseRate,0) as nvarchar)+',@CustomerGroupDiscount='+cast(isnull(@CustomerGroupDiscount,0) as nvarchar)+',@NoTax='+cast(@NoTax as nvarchar)+',@CustomerDiscount1='+cast(isnull(@CustomerDiscount1,0) as nvarchar)+',@CustomerDiscount2='+cast(isnull(@CustomerDiscount2,0) as nvarchar)+',@CustomerDiscount3='+cast(isnull(@CustomerDiscount3,0) as nvarchar)+',@ProductSQLType='''+cast(isnull(@ProductSQLType,'4') as nvarchar(2))+''',@DepotID='''+cast(@DepotID as nvarchar(10))+''',@UseCurrencyType='''+REPLACE(cast(isnull(@UseCurrencyType,'1') as nvarchar(10)),'''','''''')+''',@CurrencyPriceType='''+REPLACE(cast(isnull(@CurrencyPriceType,'1') as nvarchar(20)),'''','''''')+''',@PaymentMethodID='''+cast(@PaymentMethodID as nvarchar(10))+''',@CartTotal = @CartTotal OUTPUT;
			
						if @CartTotal>=@CartLimit
							UPDATE Cartdetail SET SpecialDiscount4=@CustomerDiscount3 WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
							else
							UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
 
						END
						Else
							UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''

'


if @ParameterOrder&power(2,13)=  POWER(2,13) 
select @SQLURUN+='
  create table #PROVACART (ProductID int,DiscountID int,Discount1 decimal(18,6),Discount2 decimal(18,6),Discount3  decimal(18,6),Discount4  decimal(18,6),Discount5 decimal(18,6),Discount6 decimal(18,6),Discount7 decimal(18,6),Discount8 decimal(18,6),Discount9 decimal(18,6),Discount10 decimal(18,6),Discount11 decimal(18,6),Discount12 decimal(18,6),Discount13 decimal(18,6),Discount14 decimal(18,6),SpecialDiscount4 decimal(18,6),SpecialDiscount5 decimal(18,6),SpecialDiscount6 decimal(18,6),CompanyDiscountID int,ProductVariationID int,CategoryID int ,CategoryPaths nvarchar(500),CategoryName nvarchar(500))
  
  insert into #PROVACART (ProductID,DiscountID,Discount1,Discount2,Discount3,Discount4,Discount5,Discount6,Discount7,Discount8,Discount9,Discount10,Discount11,Discount12,Discount13,Discount14,SpecialDiscount4,SpecialDiscount5,SpecialDiscount6,CompanyDiscountID,ProductVariationID,CategoryID,CategoryPaths,CategoryName)'
else

select @SQLURUN+='
  create table #PROVACART (ProductID int,DiscountID int,Discount1 decimal(18,6),Discount2 decimal(18,6),Discount3  decimal(18,6),Discount4  decimal(18,6),Discount5 decimal(18,6),Discount6 decimal(18,6),Discount7 decimal(18,6),Discount8 decimal(18,6),Discount9 decimal(18,6),Discount10 decimal(18,6),Discount11 decimal(18,6),Discount12 decimal(18,6),Discount13 decimal(18,6),Discount14 decimal(18,6),SpecialDiscount4 decimal(18,6),SpecialDiscount5 decimal(18,6),SpecialDiscount6 decimal(18,6),CompanyDiscountID int,ProductVariationID int)
  
  insert into #PROVACART (ProductID,DiscountID,Discount1,Discount2,Discount3,Discount4,Discount5,Discount6,Discount7,Discount8,Discount9,Discount10,Discount11,Discount12,Discount13,Discount14,SpecialDiscount4,SpecialDiscount5,SpecialDiscount6,CompanyDiscountID,ProductVariationID)'

select @SQLURUN+='

  select distinct Product.ProductID,

  '
		if @ParameterSoftware=0
		Begin
		SELECT @SQLURUN +='0 as DiscountID,
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6,'
		end
		else
		begin
			SELECT @SQLURUN +='
			Discount.DiscountID,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount1,0)) as Discount1,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount2,0)) as Discount2,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount3,0)) as Discount3,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount4,0)) as Discount4,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount5,0)) as Discount5, '
			/* Çağrı Saygılı için yapıldı. Eğer 1 gelirse Discount6 devreye giriyor. NULL yada sıfır ise Discount 6 0 gidiyor. */
			if @PaymentType=0
			SELECT @SQLURUN +='
			isnull(Discount.Discount6,0) as Discount6, '
			else
			SELECT @SQLURUN +=' 0 as Discount6, '
		end
			SELECT @SQLURUN +='
			IIF('+ @DiscountOptionString + '  ,0,@CustomerDiscount '
			if CAST(@ParameterSoftware AS NVARCHAR)<>0
			SELECT @SQLURUN +='+ ISNULL(Discount.AdditionalDiscount,0) '
			
			SELECT @SQLURUN +=') as Discount7, '

			


			SELECT @SQLURUN +='
		

			IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount1,0))) as Discount8,
			IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount2,0))) as Discount9,
			IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,
			
			iif(company.ParameterCompany&power(2,9)=power(2,9),0,isnull(Company.CustomerDiscount3,0))
			)) as Discount10,'

			if @ParameterAdmin&power(CONVERT(bigint,2),31)=  power(CONVERT(bigint,2),31)
				SELECT @SQLURUN +=' IIF(' + @DiscountOptionString + '  ,0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11, '
			else
				SELECT @SQLURUN +=' IIF(' + @DiscountOptionString + '  ,0,0) AS Discount11, '

			SELECT @SQLURUN +='
			IIF(' + @DiscountOptionString + '  ,0,@CustomerExtraDiscount) as Discount12,'


			 if CAST(@DiscountOption AS NVARCHAR)<>4
				SELECT @SQLURUN +='
					IIF((ISNULL(CartDetail.PriceValue,0)>0),0,CASE	
					WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
					isnull(cast(ISNULL(Price.PriceRatio,0) as decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')),0)
					ELSE
					0
					end) as Discount13, '
			else
				SELECT @SQLURUN +='
					IIF((ISNULL(CartDetail.PriceValue,0)>0),0,CASE	
					WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
					isnull(cast(ISNULL(Price.PriceRatio,0) as decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')),0)
					ELSE
					0
					end) as Discount13, '


		SELECT @SQLURUN +='		
			IIF(' + @DiscountOptionString + '  ,0,@CustomerGroupDiscount) as Discount14,
			CAST(ISNULL(cartdetail.SpecialDiscount4,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount4,
			CAST(ISNULL(cartdetail.SpecialDiscount5,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount5,
			CAST(ISNULL(cartdetail.SpecialDiscount6,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount6, 
			'


						if @ParameterSoftware=0
						 SELECT @SQLURUN +=' 0 as CompanyDiscountID'
						 else
						 SELECT @SQLURUN +=' ISNULL(Discount.CompanyID,0) as CompanyDiscountID'

		select @SQLURUN+=',CartDetail.ProductVariationID'

			
			/* Sepet ürünlerini kategoriye göre gurupla */
		if @ParameterOrder&power(2,13)=  POWER(2,13) 
			  select @SQLURUN+=', ProductCategory.CategoryID
			,STUFF(ISNULL((SELECT '', '' + CategoryLanguage.Name  FROM Category with (nolock) INNER JOIN CategoryLanguage with (nolock) ON CategoryLanguage.CategoryID = Category.CategoryID WHERE Category.CategoryID IN (SELECT	*  FROM dbo.SplitCategory(ProductCategory.CategoryID)) and CategoryLanguage.LanguageCode='''+@LanguageCodeS+'''  GROUP BY CategoryLanguage.Name,Category.CategoryID order by Category.CategoryID  FOR xml PATH (''''), TYPE).value(''.'', ''VARCHAR(max)''), ''''), 1, 2, '''') CategoryPaths, 
				  ISNULL((SELECT top 1 CategoryLanguage.NAME FROM Category with (nolock)
			  INNER JOIN CategoryLanguage with (nolock)
				ON CategoryLanguage.CategoryID = Category.CategoryID
			  INNER JOIN ProductCategory x with (nolock)
				ON x.CategoryID = Category.CategoryID
			  WHERE Category.CategoryID IN (SELECT * FROM dbo.SplitCategory(ProductCategory.CategoryID)) and CategoryLanguage.LanguageCode='''+@LanguageCodeS+'''
			  GROUP BY CategoryLanguage.Name  FOR xml PATH (''''), TYPE).value(''.'', ''VARCHAR(max)''), '''') CategoryName '


		select @SQLURUN+='
		  from Product
		  INNER JOIN CartDetail with (nolock) ON CartDetail.ProductID=Product.ProductID 
		  inner join price with (nolock) on CartDetail.PriceID=Price.PriceID
		  LEFT JOIN Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID
		  LEFT OUTER JOIN  Company with (nolock) ON Customer.CompanyID = Company.CompanyID  
		'
/*Discount tablo join*/
	if  @ParameterSoftware<>0
	BEGIN
		IF @DBName='b2beurobump' or @DBName='b2bsaygili' or @DBName='b2barfel'
		BEGIN
			SELECT @SQLURUN+= '  

			LEFT JOIN Discount with (nolock) ON ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL(Discount.ProductDiscountID, 0))

			AND ISNULL(Product.ProductDiscountID2, 0) = IIF(ISNULL(Discount.ProductDiscountID, 0) <> 0, ISNULL(Discount.ProductDiscountID2, ISNULL(Product.ProductDiscountID2, 0)), ISNULL(Discount.ProductDiscountID2, 0))
			'
						
			SELECT @SQLURUN+= ' 
			AND ISNULL(Discount.CompanyID, 0) = IIF (ISNULL(Discount.CompanyID, 0) <> 0,' + CAST(@CompanyID AS NVARCHAR) + ',ISNULL(Discount.CompanyID, 0))
			AND ISNULL(Discount.CustomerDiscountID, 0) = IIF (ISNULL(Discount.CustomerDiscountID, 0) <> 0,
			IIF(ISNULL(Discount.CompanyID, 0) <> 0,ISNULL(Discount.CustomerDiscountID, 0),	' + CAST(@CustomerDiscountID AS NVARCHAR) + ')
		,ISNULL(Discount.CustomerDiscountID, 0))
			'
			
			/* SELECT @SQLSIMULASYON+= ' */
			/* (ISNULL(Discount.CompanyID,0) = ' + CAST(@CompanyID AS NVARCHAR) + '	or */
			/* Discount.CustomerDiscountID= ' + CAST(@CustomerDiscountID AS NVARCHAR) + ') */
			/* ' */
		END
			ELSE
				BEGIN
					SELECT @SQLURUN+= '  
					LEFT JOIN    Discount with (nolock) ON Product.ProductDiscountID= Discount.ProductDiscountID '

					IF @ParameterSoftware in (1,4)
					SELECT @SQLURUN+= '   and Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)
					IF @ParameterSoftware in (2 ,3)
					SELECT @SQLURUN+= '   and Discount.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
				END
	END


				  /* Sepet ürünlerini kategoriye göre gurupla */
					 if @ParameterOrder&power(2,13)=  POWER(2,13) 
							 SELECT @SQLURUN +='
							 left join Category with (nolock) on Category.Code=Product.CategoryCode1 
							 LEFT JOIN ProductCategory with (nolock)
				  ON Product.ProductID = ProductCategory.ProductID
				  AND ProductCategory.categoryID = Category.CategoryID '



				if @ParameterAdmin&power(2,20)=  POWER(2,20) or   @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand as CompanyBrandProduct on Product.ProductID=CompanyBrandProduct.ProductID  '
						if CAST(@CompanyID AS NVARCHAR) <>'0'
							SELECT @SQLURUN += '  AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End

			if @ParameterAdmin&power(2,19)=  POWER(2,19) or @ParameterAdmin&power(CONVERT(bigint,2),31)=power(CONVERT(bigint,2),31)
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand on Product.BrandID=CompanyBrand.BrandID  '
						if CAST(@CompanyID AS NVARCHAR) <>'0'
							SELECT @SQLURUN += '  AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End
			
		SET @SQLURUN+=' WHERE Product.Deleted=0 and Product.Active=1'
			/*MASPAR, Eğer Customer Admin ise Tüm carilerin sepetini görecek. Bu nedenle CompanyID ile select yapılıyor. Değil ise CustomerID
			Tüm sepeti görür*/
			if @ParameterCustomer=POWER(2,8) and not CAST(@CompanyID AS NVARCHAR(50)) is null
				begin
					SET @SQLURUN+='AND CartDetail.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
				end
				else
				begin
					SET @SQLURUN+=' AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				'
				/*MASPAR Cartdetail de UseraccountID filtresi koydum. Eğer Temsilci CartAdmin olmayan bir kullanıcı ile giriyorsa kendi eklediği ürünleri görebiliyor. CartAdmin kullanıcı ile girer ise tüm sepeti görebilecek. Müşteri temsilcisi değil ise ve CartAdmin değil ise sadece kendi eklediği ürünleri görebiliyor.*/
					if (@DBName='b2bmaspar' or @DBName='demo3') and not @UserAccountID is null
						SET @SQLURUN+=' and CartDetail.UserAccountID='''+CAST(@UserAccountID AS NVARCHAR(50))+''' '
				end

			IF @CartID IS NOT NULL AND @CartID<>0
				SET @SQLURUN+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+''
			ELSE

			SET @SQLURUN+=' AND isnull(CartDetail.CartID,0)=0 '
			IF (ISNULL(@CartTime,0)=1)
			SET @SQLURUN+=' AND CartDetail.ExpiryDate > GETDATE() '
		
			Set @SQLURUN+=' and isnull(Cartdetail.OrderID,0)=0 '
		
			SELECT @SQLURUN += 
			'	
			DELETE #PROVACART FROM #PROVACART   LEFT OUTER JOIN
			(
			SELECT 
			MAX(CompanyDiscountID) AS RowId
			FROM #PROVACART
			) AS KeepRows ON #PROVACART.CompanyDiscountID = KeepRows.RowId
			WHERE KeepRows.RowId IS NULL; '


/*Sepet Select*/
			select @SQLURUN+='
			 SELECT '
			 
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice)* (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '

			if  @PaymentMethodID=1
				 select @SQLURUN+='* ((isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
			AS UnitPrice,
			'
			END

			if @VariationShow<>0
			select @SQLURUN+='
			VariationCode1,VariationCode2,VariationDescription1,VariationDescription2, '
			else 
			select @SQLURUN+='NULL as VariationCode1,NULL as VariationCode2,NULL as VariationDescription1,NULL as VariationDescription2, '

select @SQLURUN+='
CustomerAddress.AddressDefinition,ProductLanguage.FriendlyName as FriendlyName,BrandLanguage.FriendlyName as FriendlyUrl,Product.CriticStockNumber,ProductVariation.Barcode,isnull(CartDetail.Active,1) as Active,'

						/* Depoya göre sepete ekle */
						if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
							SELECT @SQLURUN += ' isnull(isnull(stock.Stocknumber,0)-isnull(stock.StocknumberBuffer,0),0) as  Stocknumber, '
						/* Depo Gizleme */
						ELSE IF @ParameterAdmin&POWER(2,22)=POWER(2,22)
							SELECT @SQLURUN += ' tbldepot.Stocknumber, '
						ELSE
							SELECT @SQLURUN += ' isnull(isnull(ProductVariation.Stocknumber,0)-isnull(ProductVariation.StocknumberBuffer,0),0) as  Stocknumber, '



select @SQLURUN   +='OptionPrice,Brand.Name as BrandName,Brand.BrandID as BrandID,Brand.Logo,Product.OEM as OEMCode,'

				/* Kullanılmıyor diye null gerkirse ilerde Prove.Expiry gönder */
		/*		if CAST(@ParameterSoftware AS NVARCHAR)<>0
				SELECT @SQLURUN += 'NULL as Expiry,'
				else*/
				SELECT @SQLURUN += 'NULL as Expiry,'

select @SQLURUN  += 'Prova.Discount1,Prova.Discount2,Prova.Discount3,Prova.Discount4,Prova.Discount5,Prova.Discount6,Prova.Discount7,Prova.Discount8,Prova.Discount9,Prova.Discount10,Prova.Discount11,Prova.Discount12,Prova.Discount13,Prova.Discount14,Prova.SpecialDiscount4,Prova.SpecialDiscount5,Prova.SpecialDiscount6, Currency.CurrencyCode,Currency.CurrencyToken,cast(ISNULL(iif(Product.PackageQuantity=0,1,Product.PackageQuantity), 1) as int) AS PackageQuantity,iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as FixedPurchaseCount,Product.ManufacturerPartNumber,Prova.ProductID,null as CategoryPath,

(Product.ProductHeight*Product.ProductWidth*Product.ProductDepth*CartDetail.Quantity) AS DimensionalWeight,

isnull(Product.NotUseInstallment,0) as NotUseInstallment,CartDetail.promotionID,CartDetail.IsItCartPromotion, Product.ByDesi,isnull(Product.ShippingCost,0) as ShippingCost,Price.PriceID, CartDetail.ExpiryDate,CartDetail.ID as CartID,CartDetail.ProductVariationID, iIF(@TaxFree=1,0,isnull(product.taxratio,0)) as TaxRatio,isnull(Product.ProductDesi,0)*CartDetail.Quantity AS ProductDesi,			   isnull(PackageLanguagePrice.PackageName,PackageLanguage.PackageName) as PackageName,isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode,Product.ProductShortCode as ProductShortCode, Product.ProductWeight,ProductVolume,			   Product.ProductWidth,Product.ProductHeight,Product.ProductDepth,CartDetail.Quantity,NULL as ProductCount,CartDetail.ProductNote,Price.PriceChangeID,ProductLanguage.ProductShortDescription as ProductShortDescription, '

if @VariationShow<>0
select @SQLURUN  += '
ProductLanguage.ProductName + '' '' + isnull(VariationDescription1,'''') + '' '' + isnull(VariationDescription2,'''') as ProductName , '
else
select @SQLURUN  += '
ProductLanguage.ProductName, '

if @VariationShow<>0
select @SQLURUN  += '

			   iif((SELECT TOP 1
    ImageUrl
  FROM ProductImages WITH (NOLOCK)
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = Prova.ProductID
  ORDER BY SortNo)
  IS NULL, Product.ImageUrl, (SELECT TOP 1
    ImageUrl
  FROM ProductImages WITH (NOLOCK)
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = Prova.ProductID
  ORDER BY SortNo)
  ) AS ImageUrl,'
  else
select @SQLURUN  += '
		Product.ImageUrl,	 '

		select @SQLURUN  += '
			 Productvariation.ProductvariationCode,CartDetail.ParrentProductVariationID,			
			 CASE @CurrencyID 
				when 0 then Currency.'+@PriceBy+'
			ELSE @Saleprice
			END AS ExchangePrice,

			CASE @CurrencyID
				when 0 then Currency.CurrencyToken
			ELSE @CurrencyTokenChanged
			END AS CurrencyTokenChanged,

			CASE @CurrencyID
			when 0 then CurrencyRetail.CurrencyToken
			ELSE @CurrencyTokenChanged
			END AS RetailPriceCurrencyToken,

			CASE @CurrencyID
			when 0 then Currency.CurrencyCode
			ELSE @CurrencyCodeChanged
			END AS CurrencyCodeChanged,

		

			ISNULL(Price.PriceValue *@CustomerIncreaseRate,0) AS PriceValue, '
			 
			/*ActualPrice BEGIN*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS ActualPrice,'
			END
			ELSE
			BEGIN
			 select @SQLURUN+='
			CAST(iif(ISNULL(Price.Price,0)=0,ISNULL(Price.PriceValue,0),ISNULL(Price.Price,0))*@CustomerIncreaseRate *(iIF(@NoTax=1,0,isnull(product.taxratio,0))+100)/100 '
			
			if  @PaymentMethodID=1
				 select @SQLURUN+=' * ((isnull(Brand.Ratio,0)+100)/100) '
			if  @PaymentMethodID=2
				 select @SQLURUN+=' * ((isnull(Brand.TransferRatio,0)+100)/100) '


			select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as ActualPrice, '
			END
			/*ActualPrice END*/

			/*NormalPrice BEGIN*/
			 select @SQLURUN+='
			 cast( '
			 
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS NormalPrice,'
			END
			ELSE
			BEGIN

			if @DBName='B2BArtlastik'
			begin
			Select @SQLURUN +=' (Price.RetailPrice'
			end
			else
			begin
			SELECT @SQLURUN +='
			IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice),
			Currency.saleprice /isnull(@Saleprice,1) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '
			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate) 
			'
			/* select @TaxInRatio,@NoTax return */
			/* IF @TaxInRatio = 1 and @NoTax=0 */
			/* SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' */
			
			end

			END
		
			 SELECT @SQLURUN += '
			 *iIF(Prova.Discount1>0 or Prova.Discount2>0 or Prova.Discount3>0 or Prova.Discount4>0 or Prova.Discount5>0 or Prova.Discount6>0 or Prova.Discount12>0 or Prova.Discount13>0 or Prova.Discount14>0,1,@CustomerIncreaseRate ) '

			  /*if  @PaymentMethodID=1
				 select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			select @SQLURUN+='
			 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as NormalPrice , '
			 	 /*NormalPrice END*/

				 /*RetailPrice Begin*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS RetailPrice,'
			END
			else
			begin
			
			 select @SQLURUN+='Cast(CurrencyRetail.saleprice /isnull(@Saleprice,1) *Price.RetailPrice'
			 IF @TaxInRatio = 1 and @NoTax=0
				SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
			
						select @SQLURUN+='
			 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as RetailPrice , '
			end
				 /*RetailPrice End*/



			 select @SQLURUN+='
			 cast(isnull(iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))*Cartdetail.Quantity* '
			 
			 			 /*GeneralTotal BEGIN*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS GeneralTotal,'
			END
			ELSE
			BEGIN

			if @DBName='B2BArtlastik'
			begin
			Select @SQLURUN +=' (Price.RetailPrice'
			end
			else
			begin
			SELECT @SQLURUN +='
			IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue,
			Currency.saleprice /isnull(@Saleprice,1) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '
			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate 
			'

				 select @SQLURUN+='
			 * (1 - Prova.Discount1 / 100) * (1 - Prova.Discount2 / 100) * (1 - Prova.Discount3 / 100) * (1 - Prova.Discount4 / 100) * (1 - Prova.Discount5 / 100) * (1 - Prova.Discount6 / 100) * (1 - Prova.Discount7 / 100) * (1 - Prova.Discount8 / 100) * (1 - Prova.Discount9 / 100) * (1 - Prova.Discount10 / 100) * (1 - Prova.Discount11 / 100) * (1 - Prova.Discount12 / 100) * (1 - Prova.Discount13 / 100) * (1 - Prova.Discount14 / 100) * (1 - Prova.SpecialDiscount4 / 100) * (1 - Prova.SpecialDiscount5 / 100) * (1 - Prova.SpecialDiscount6 / 100) '
			
			IF @NoTax=0
				SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
			
			end

			END
			 /*NormalPrice END*/
			 
			select @SQLURUN+=' 
			 )*@CustomerIncreaseRate,0) '

			 /*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			  select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as GeneralTotal,'
			  /*GeneralTotal END*/

			 /*UnitPriceBEGIN*/
			   select @SQLURUN+='
			 Cast (iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))* '
			
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice)* (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '

			if  @PaymentMethodID=1
				 select @SQLURUN+='* ((isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))	'
			END 
			/*Price end*/

			 select @SQLURUN+='
			 * (1 - Prova.Discount1 / 100) * (1 - Prova.Discount2 / 100) * (1 - Prova.Discount3 / 100) * (1 - Prova.Discount4 / 100) * (1 - Prova.Discount5 / 100) * (1 - Prova.Discount6 / 100) * (1 - Prova.Discount7 / 100) * (1 - Prova.Discount8 / 100) * (1 - Prova.Discount9 / 100) * (1 - Prova.Discount10 / 100) * (1 - Prova.Discount11 / 100) * (1 - Prova.Discount12 / 100) * (1 - Prova.Discount13 / 100) * (1 - Prova.Discount14 / 100) * (1 - Prova.SpecialDiscount4 / 100) * (1 - Prova.SpecialDiscount5 / 100) * (1 - Prova.SpecialDiscount6 / 100) '

			/*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			  select @SQLURUN+='
			 as DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as Price , '

			 	 /*UnitPriceEND*/

/* ========================================================================================================================================= */

				 /*PriceWithOrWithoutTaxBEGIN*/
			   select @SQLURUN+='
			 Cast (iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))* '
			
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice)* (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate '
			
			
			
	
									IF @TaxInRatio = 0 or @TaxInRatio = 3	
								Begin
									SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
								End


			if  @PaymentMethodID=1
				 select @SQLURUN+='* (isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))	'
			END 
			/*Price end*/

			 select @SQLURUN+='
			 * (1 - Prova.Discount1 / 100) * (1 - Prova.Discount2 / 100) * (1 - Prova.Discount3 / 100) * (1 - Prova.Discount4 / 100) * (1 - Prova.Discount5 / 100) * (1 - Prova.Discount6 / 100) * (1 - Prova.Discount7 / 100) * (1 - Prova.Discount8 / 100) * (1 - Prova.Discount9 / 100) * (1 - Prova.Discount10 / 100) * (1 - Prova.Discount11 / 100) * (1 - Prova.Discount12 / 100) * (1 - Prova.Discount13 / 100) * (1 - Prova.Discount14 / 100) * (1 - Prova.SpecialDiscount4 / 100) * (1 - Prova.SpecialDiscount5 / 100) * (1 - Prova.SpecialDiscount6 / 100) '

			/*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			  select @SQLURUN+='
			 as DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as PriceWithOrWithoutTax , '

			 	 /*PriceWithOrWithoutTaxEND*/
  select @SQLURUN+=''

  	SELECT @SQLURUN += ' CAST((ISNULL(Price.RetailPrice,0)'
								IF @TaxInRatio = 0 or @TaxInRatio = 3	
								Begin
									SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
								End

						SELECT @SQLURUN += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPriceWithOrWithoutTax,'

/* ====================================================================================================================================== */

			   select @SQLURUN+='
			 StockTypeLanguage.Name AS StockTypeName, '

		
			select @SQLURUN+=' cast(iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))*Cartdetail.Quantity* '
			
			/*Price Begin*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice)* (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '

			if  @PaymentMethodID=1
				 select @SQLURUN+='* ((isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))	'
			END 
			/*Price end*/ 
			
			select @SQLURUN+='
			* (1 - Prova.Discount1 / 100) * (1 - Prova.Discount2 / 100) * (1 - Prova.Discount3 / 100) * (1 - Prova.Discount4 / 100) * (1 - Prova.Discount5 / 100) * (1 - Prova.Discount6 / 100) * (1 - Prova.Discount7 / 100) * (1 - Prova.Discount8 / 100) * (1 - Prova.Discount9 / 100) * (1 - Prova.Discount10 / 100) * (1 - Prova.Discount11 / 100) * (1 - Prova.Discount12 / 100) * (1 - Prova.Discount13 / 100) * (1 - Prova.Discount14 / 100)* (1 - Prova.SpecialDiscount4 / 100) * (1 - Prova.SpecialDiscount5 / 100) * (1 - Prova.SpecialDiscount6 / 100) /((iIF(@NoTax=1,0,TaxRatio)+100)/100)'
			/*if  @PaymentMethodID=1
			 select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/
			
			 select @SQLURUN+='
			AS DECIMAL(18,2)) as SubTotalPrice, '
			
			select @SQLURUN+='
			 cast(iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))*Cartdetail.Quantity* '
			 
			 /*Price Begin*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice)* (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '

			if  @PaymentMethodID=1
				 select @SQLURUN+='* ((isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))	'
			END 
			/*Price end*/  
			 
			  select @SQLURUN+='
			 * (1 - Prova.Discount1 / 100) * (1 - Prova.Discount2 / 100) * (1 - Prova.Discount3 / 100) * (1 - Prova.Discount4 / 100) * (1 - Prova.Discount5 / 100) * (1 - Prova.Discount6 / 100) * (1 - Prova.Discount7 / 100) * (1 - Prova.Discount8 / 100) * (1 - Prova.Discount9 / 100) * (1 - Prova.Discount10 / 100) * (1 - Prova.Discount11 / 100) * (1 - Prova.Discount12 / 100) * (1 - Prova.Discount13 / 100) * (1 - Prova.Discount14 / 100)* (1 - Prova.SpecialDiscount4 / 100) * (1 - Prova.SpecialDiscount5 / 100) * (1 - Prova.SpecialDiscount6 / 100) /((iIF(@NoTax=1,0,TaxRatio)+100)/100)*(TaxRatio)/100 '
			 /*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			 select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SubTaxPrice , '
			 
			 select @SQLURUN+='
			 cast(iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))*Cartdetail.Quantity*'
			 
			 /*ActualPrice BEGIN*/
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS ActualPrice,'
			END
			ELSE
			BEGIN
			 select @SQLURUN+='
			CAST(iif(ISNULL(Price.Price,0)=0,ISNULL(Price.PriceValue,0),ISNULL(Price.Price,0))*@CustomerIncreaseRate*(iIF(@NoTax=1,0,isnull(product.taxratio,0))+100)/100 '
			
			if  @PaymentMethodID=1
				 select @SQLURUN+=' * ((isnull(Brand.Ratio,0)+100)/100) '
			if  @PaymentMethodID=2
				 select @SQLURUN+=' * ((isnull(Brand.TransferRatio,0)+100)/100) '


			select @SQLURUN+='
			AS DECIMAL(18,6)) 
			 '
			END
			/*ActualPrice END*/
			 
			  select @SQLURUN+='
			 /((iIF(@NoTax=1,0,TaxRatio)+100)/100)*(TaxRatio)/100 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SubActualTaxPrice,'
			 
			 select @SQLURUN+='
			 Product.Field1,Product.Field2,Product.Field3,Product.Field4,isnull(Cartdetail.PaymentType,0) as PaymentType, Customer.FirstName+'' ''+Customer.LastName as CustomerName,UserAccount.Firstname+'' ''+UserAccount.Lastname as UserAccountName,Depot.DepotName,Depot.DepotID,Cartdetail.UserAccountID,'''+CAST(@ParameterCustomer AS NVARCHAR(50))+''' as ParameterCustomer  '
			
						   if @ParameterOrder&power(2,13)=  POWER(2,13) 
 	select @SQLURUN+=',Prova.CategoryID,Prova.CategoryPaths,Prova.CategoryName '


			   select @SQLURUN+='		
			 FROM #PROVACART  as Prova
			 inner join Product on Prova.ProductID=Product.ProductID
			 INNER JOIN ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID AND ProductLanguage.LanguageCode='''+@LanguageCodeS+'''
			 INNER JOIN CartDetail with (nolock) ON CartDetail.ProductID=Prova.ProductID and CartDetail.ProductVariationID=Prova.ProductVariationID  
			 INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID
			 INNER JOIN Price with (nolock) ON CartDetail.PriceID=Price.PriceID
			 INNER JOIN Currency ON Currency.CurrencyID = iIF(Price.CurrencyID>0,Price.CurrencyID,Product.CurrencyID) 
			 LEFT JOIN Currency as CurrencyRetail ON CurrencyRetail.CurrencyID=iIF(Price.RetailPriceCurrencyID > 0, Price.RetailPriceCurrencyID, Product.CurrencyID) 
			 LEFT JOIN PackageLanguage with (nolock) on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
			 LEFT JOIN PackageLanguage  as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+''' 
			 INNER JOIN StockTypeLanguage with (nolock) ON Product.StockTypeID = StockTypeLanguage.StockTypeID 	AND StockTypeLanguage.LanguageCode='''+@LanguageCodeS+''' 
			 
			 '

			 /* Ürün Gizleme */
			if @ParameterAdmin&power(2,20)=  POWER(2,20) or  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand as CompanyBrandProduct with (nolock) on Product.ProductID=CompanyBrandProduct.ProductID AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)   
				End

			/* Marka Gizleme */
			if @ParameterAdmin&power(2,19)=  POWER(2,19) or @ParameterAdmin&power(CONVERT(bigint,2),31)=power(CONVERT(bigint,2),31)
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand with (nolock) on Product.BrandID=CompanyBrand.BrandID AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End

				select @SQLURUN+='	
						LEFT JOIN Brand with (nolock) ON Product.BrandID=Brand.BrandID
						LEFT OUTER JOIN
                        BrandLanguage with (nolock) ON BrandLanguage.BrandID = Product.BrandID  AND BrandLanguage.LanguageCode = '''+@LanguageCodeS+'''
						LEFT JOIN Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID
						LEFT OUTER JOIN  Company with (nolock) ON Customer.CompanyID = Company.CompanyID  
						LEFT OUTER JOIN UserAccount with (nolock) ON CartDetail.UserAccountID=UserAccount.UserAccountID
						LEFT JOIN  CustomerAddress with (nolock) ON CartDetail.CustomerAddressID=CustomerAddress.CustomerAddressID
						'
					SELECT @SQLURUN += 'left join Depot with (nolock) on Depot.DepotID=CartDetail.DepotID '
				/*Depoya göre sepete ekleme*/
				if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
				SELECT @SQLURUN += 'left join Stock with (nolock) on Stock.ProductID=CartDetail.ProductID and Stock.DepotID=CartDetail.DepotID '
				
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22)  and not CAST(@CompanyID AS NVARCHAR(50)) is null
				BEGIN
						select @SQLURUN+='	
								INNER JOIN (SELECT '
	
						select @SQLURUN+='			
								SUM(isnull(StockNumber,0))-sum(isnull(stocknumberBuffer,0)) AS StockNumber, '
				
						select @SQLURUN+='			
								stock.ProductVariationID FROM Stock with (nolock)
								INNER JOIN depot with (nolock) ON Depot.DepotID=stock.DepotID
								LEFT JOIN CompanyBrand  with (nolock)  ON  Depot.DepotID = CompanyBrand.DepotID and CompanyBrand.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '

								IF @UserAccountID IS NULL  or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)	
									select @SQLURUN+='	WHERE CompanyBrand.DepotID IS NULL '
								
								select @SQLURUN+='	GROUP BY Stock.ProductVariationID '
								
								select @SQLURUN+='
								) AS tbldepot ON tbldepot.	ProductVariationID=CartDetail.ProductVariationID '
					END

					if @VariationShow<>0
			SELECT @SQLURUN += '
			 LEFT JOIN (SELECT VariationCode as VariationCode1 ,variationvaluelanguage.Name as VariationDescription1,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 	)as tbl1 on tbl1.VariationvalueID=ProductVariation.VariationValueID1 
						LEFT JOIN (SELECT VariationCode as VariationCode2,variationvaluelanguage.Name as VariationDescription2,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 
						)as tbl2 on tbl2.VariationvalueID=ProductVariation.VariationValueID2

			 '

			 SELECT @SQLURUN +='	  LEFT JOIN 
		 				(

		 				/*MASPAR CarDetail.CustomerID yerine CompanyID ile join yaptım.*/ 

		 					SELECT Sum(price) as OptionPrice,CartDetail.ID,CartDetail.ProductID From ProductOption with (nolock)
		 					LEFT JOIN CartDetail with (nolock) ON ProductOption.ProductID=CartDetail.ProductID AND CartDetail.CompanyID='''+CAST(isnull(@CompanyID,0) AS NVARCHAR(50))+'''
		 					Where ProductOption.VariationValueID in (
		 					SELECT ID From fnSplitter((CartDetail.ProductOptionIDS)))
		 					group by CartDetail.ProductID ,CartDetail.ID
		 				) as tbloption ON tbloption.ID=Cartdetail.ID
		 			'
					
		SET @SQLURUN+=' WHERE Product.Deleted=0 and Product.Active=1'
			/*MASPAR, Eğer Customer Admin ise Tüm carilerin sepetini görecek. Bu nedenle CompanyID ile select yapılıyor. Değil ise CustomerID
			Tüm sepeti görür*/
			if @ParameterCustomer=POWER(2,8) and not CAST(@CompanyID AS NVARCHAR(50)) is null
				begin
					SET @SQLURUN+='AND CartDetail.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
				end
				else
				begin
					SET @SQLURUN+=' AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				'
				/*MASPAR Cartdetail de UseraccountID filtresi koydum. Eğer Temsilci CartAdmin olmayan bir kullanıcı ile giriyorsa kendi eklediği ürünleri görebiliyor. CartAdmin kullanıcı ile girer ise tüm sepeti görebilecek. Müşteri temsilcisi değil ise ve CartAdmin değil ise sadece kendi eklediği ürünleri görebiliyor.*/
					if (@DBName='b2bmaspar' or @DBName='demo3') and not @UserAccountID is null
						SET @SQLURUN+=' and CartDetail.UserAccountID='''+CAST(@UserAccountID AS NVARCHAR(50))+''' '
				end

			IF @CartID IS NOT NULL AND @CartID<>0
				SET @SQLURUN+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+''
			ELSE

			SET @SQLURUN+=' AND isnull(CartDetail.CartID,0)=0 '
			IF (ISNULL(@CartTime,0)=1)
			SET @SQLURUN+=' AND CartDetail.ExpiryDate > GETDATE() '
		
			Set @SQLURUN+=' and isnull(Cartdetail.OrderID,0)=0 '


			 /*Sepet ürünlerini Kategorilere göre grupla*/
			  if @ParameterOrder&power(2,13)=  POWER(2,13) 
			    select @SQLURUN+='	
			 ORDER BY CategoryPaths '
			else
			  select @SQLURUN+='	order by Cartdetail.CreateDate '

	select @SQLURUN+=' IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART '
	
	exec (@SQLURUN)
	/* select (@SQLURUN) */

	END










GO
